import { Router } from 'express';
import { z } from 'zod';
import { env } from '../env';
import { requireAuth } from '../middleware/auth';
import { HttpError } from '../middleware/error';

/// Subtitles for the web player and the apps, from two providers:
///
/// - Wyzie Subs (sub.wyzie.io), used first when WYZIE_API_KEY is set. A
///   free key allows 1,000 requests a day (a search or a download is one
///   each), and its key must never ship inside an app, hence this proxy.
/// - OpenSubtitles, the fallback. Its free account allows only about 20
///   downloads a day, shared by every user, so it runs out quickly on its
///   own. Browsers can't call it directly either (its CORS preflight
///   rejects the Api-Key header).
///
/// Both are searched at once; Wyzie's tracks are listed first and
/// OpenSubtitles' after them, so a track that fails still leaves others.
const router = Router();
router.use(requireAuth);

const OS_BASE = 'https://api.opensubtitles.com/api/v1';
const WYZIE_BASE = 'https://sub.wyzie.io';

// Vercel ends a request after 10 s, so with both providers searched at
// once neither may take longer than this.
const SEARCH_TIMEOUT_MS = 6500;

const osHeaders = (token?: string): Record<string, string> => ({
  'Api-Key': env.OPENSUBTITLES_API_KEY,
  'User-Agent': env.OPENSUBTITLES_USER_AGENT,
  Accept: 'application/json',
  'Content-Type': 'application/json',
  ...(token ? { Authorization: `Bearer ${token}` } : {}),
});

/// fetch with a timeout; network failures become a 502 instead of a 500.
/// With [retry], a 429 or 5xx (OpenSubtitles rate-limits at 5 requests a
/// second and has the odd hiccup) is tried once more after a second.
async function upstream(
  url: string,
  init: RequestInit = {},
  { timeoutMs = 15_000, retry = true, name = 'OpenSubtitles' } = {},
): Promise<Response> {
  for (let attempt = 0; ; attempt++) {
    let res: Response;
    try {
      res = await fetch(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
    } catch {
      throw new HttpError(502, 'SUBTITLES_UPSTREAM', `${name} is not responding`);
    }
    if (retry && attempt === 0 && (res.status === 429 || res.status >= 500)) {
      await new Promise((r) => setTimeout(r, 1100));
      continue;
    }
    return res;
  }
}

// Logging in raises the daily download quota. Kept per warm instance.
let session: { token: string; base: string; at: number } | null = null;
const SESSION_TTL_MS = 23 * 60 * 60 * 1000;

async function osSession(): Promise<{ token?: string; base: string }> {
  if (!env.OPENSUBTITLES_USERNAME || !env.OPENSUBTITLES_PASSWORD) {
    return { base: OS_BASE };
  }
  if (session && Date.now() - session.at < SESSION_TTL_MS) return session;
  const res = await upstream(`${OS_BASE}/login`, {
    method: 'POST',
    headers: osHeaders(),
    body: JSON.stringify({
      username: env.OPENSUBTITLES_USERNAME,
      password: env.OPENSUBTITLES_PASSWORD,
    }),
  });
  if (!res.ok) {
    // Fall back to anonymous downloads rather than failing outright.
    return { base: OS_BASE };
  }
  const body = (await res.json()) as { token?: string; base_url?: string };
  if (!body.token) return { base: OS_BASE };
  session = {
    token: body.token,
    base: body.base_url ? `https://${body.base_url}/api/v1` : OS_BASE,
    at: Date.now(),
  };
  return session;
}

const searchSchema = z.object({
  tmdbId: z.coerce.number().int().positive(),
  mediaType: z.enum(['movie', 'tv']),
  season: z.coerce.number().int().positive().optional(),
  episode: z.coerce.number().int().positive().optional(),
  lang: z.string().regex(/^[a-z]{2}(-[a-z]{2})?$/i).default('en'),
  // 2 = the client understands Wyzie tracks (string `id`s). Web builds from
  // before Wyzie, still open in someone's tab, send nothing and only know
  // numeric OpenSubtitles `fileId`s.
  v: z.coerce.number().int().default(1),
});
type SearchQuery = z.infer<typeof searchSchema>;

type Track = {
  /// What to pass to GET /file/:id.
  id: string;
  source: 'wyzie' | 'opensubtitles';
  /// OpenSubtitles only; the id older clients use.
  fileId?: number;
  language: string;
  release: string;
  downloads: number;
  hearingImpaired: boolean;
};

type OsFile = { file_id: number; file_name?: string };
type OsItem = {
  attributes: {
    language?: string;
    release?: string;
    download_count?: number;
    hearing_impaired?: boolean;
    files?: OsFile[];
  };
};

async function osSearch(q: SearchQuery, timeoutMs?: number): Promise<Track[]> {
  const params = new URLSearchParams({ languages: q.lang.toLowerCase() });
  if (q.mediaType === 'movie') {
    params.set('tmdb_id', String(q.tmdbId));
    params.set('type', 'movie');
  } else {
    params.set('parent_tmdb_id', String(q.tmdbId));
    params.set('season_number', String(q.season));
    params.set('episode_number', String(q.episode));
    params.set('type', 'episode');
  }
  params.set('order_by', 'download_count');
  // OpenSubtitles redirects unsorted queries to the sorted URL, and that
  // redirect hangs from some networks.
  params.sort();
  const { base } = await osSession();
  const r = await upstream(
    `${base}/subtitles?${params}`,
    { headers: osHeaders() },
    timeoutMs ? { timeoutMs, retry: false } : {},
  );
  if (!r.ok) throw new HttpError(502, 'SUBTITLES_UPSTREAM', `OpenSubtitles search failed (${r.status})`);
  const body = (await r.json()) as { data?: OsItem[] };
  return (body.data ?? [])
    .map((d): Track | null => {
      const file = d.attributes.files?.[0];
      if (!file) return null;
      return {
        id: String(file.file_id),
        source: 'opensubtitles',
        fileId: file.file_id,
        language: d.attributes.language ?? q.lang,
        release: d.attributes.release ?? file.file_name ?? 'Subtitles',
        downloads: d.attributes.download_count ?? 0,
        hearingImpaired: d.attributes.hearing_impaired ?? false,
      };
    })
    .filter((x): x is Track => x !== null)
    .sort((a, b) => b.downloads - a.downloads);
}

type WyzieItem = {
  url?: unknown;
  language?: unknown;
  release?: unknown;
  fileName?: unknown;
  display?: unknown;
  downloadCount?: unknown;
  isHearingImpaired?: unknown;
  ai?: unknown;
  machine?: unknown;
};

/// A Wyzie download link, only if it really is one: the id the client sends
/// back carries the URL, and this proxy must not fetch anything else.
function wyzieFileUrl(raw: unknown): URL | null {
  if (typeof raw !== 'string') return null;
  try {
    const u = new URL(raw);
    const base = new URL(WYZIE_BASE);
    if (u.protocol === base.protocol && u.host === base.host && u.pathname.startsWith('/c/')) {
      return u;
    }
  } catch {
    // Not a URL.
  }
  return null;
}

const textOr = (v: unknown, fallback: string) =>
  typeof v === 'string' && v.trim() ? v.trim() : fallback;

// Every Wyzie search costs a request from the daily allowance, and people
// tend to open the same titles, so results are kept for a while.
const wyzieSearchCache = new Map<string, { at: number; tracks: Track[] }>();
const WYZIE_SEARCH_TTL_MS = 6 * 60 * 60 * 1000;
const WYZIE_SEARCH_CACHE_MAX = 300;

async function wyzieSearch(q: SearchQuery): Promise<Track[]> {
  const params = new URLSearchParams({
    id: String(q.tmdbId), // A bare number is a TMDB id to Wyzie.
    language: q.lang.toLowerCase(),
    sort: 'downloads',
    machine: 'exclude',
    limit: '30',
  });
  if (q.mediaType === 'tv') {
    params.set('season', String(q.season));
    params.set('episode', String(q.episode));
  }
  const cacheKey = params.toString();
  const hit = wyzieSearchCache.get(cacheKey);
  if (hit && Date.now() - hit.at < WYZIE_SEARCH_TTL_MS) return hit.tracks;

  params.set('key', env.WYZIE_API_KEY ?? '');
  const r = await upstream(
    `${WYZIE_BASE}/search?${params}`,
    { headers: { Accept: 'application/json' } },
    { timeoutMs: SEARCH_TIMEOUT_MS, retry: false, name: 'Wyzie Subs' },
  );
  let tracks: Track[] = [];
  if (r.status !== 404) {
    // 401/403: missing, invalid or paused key. 429: today's allowance is used up.
    if (!r.ok) throw new HttpError(502, 'SUBTITLES_UPSTREAM', `Wyzie search failed (${r.status})`);
    const body = (await r.json()) as unknown;
    const list: unknown[] = Array.isArray(body)
      ? body
      : Array.isArray((body as { data?: unknown })?.data)
        ? (body as { data: unknown[] }).data
        : [];
    tracks = list
      .map((raw): Track | null => {
        const s = raw as WyzieItem;
        // AI-translated rows cost 25 requests each to download.
        if (s.ai === true || s.machine === true) return null;
        const url = wyzieFileUrl(s.url);
        if (!url) return null;
        return {
          id: `wz.${Buffer.from(url.toString()).toString('base64url')}`,
          source: 'wyzie',
          language: textOr(s.language, q.lang),
          release: textOr(s.release, textOr(s.fileName, textOr(s.display, 'Subtitles'))),
          downloads: Number(s.downloadCount) || 0,
          hearingImpaired: s.isHearingImpaired === true,
        };
      })
      .filter((x): x is Track => x !== null);
  }
  if (wyzieSearchCache.size >= WYZIE_SEARCH_CACHE_MAX) {
    const oldest = wyzieSearchCache.keys().next().value;
    if (oldest !== undefined) wyzieSearchCache.delete(oldest);
  }
  wyzieSearchCache.set(cacheKey, { at: Date.now(), tracks });
  return tracks;
}

/// Plain subtitles ahead of SDH ones (with sound descriptions such as
/// "[DOOR CLOSES]"), keeping each group's order: the most downloaded file is
/// often SDH, and the apps pick the first track automatically.
const plainFirst = (tracks: Track[]) => [
  ...tracks.filter((t) => !t.hearingImpaired),
  ...tracks.filter((t) => t.hearingImpaired),
];

/// Subtitle tracks for a title (English unless `lang`), best first.
router.get('/', async (req, res, next) => {
  try {
    const q = searchSchema.parse(req.query);
    if (q.mediaType === 'tv' && (!q.season || !q.episode)) {
      throw new HttpError(400, 'BAD_EPISODE', 'season and episode are required for tv');
    }
    if (q.v < 2 || !env.WYZIE_API_KEY) {
      const found = await osSearch(q);
      const tracks = (q.v < 2 ? found : plainFirst(found)).slice(0, 20);
      // Older clients get exactly the fields they always did.
      res.json({
        items: tracks.map((t) =>
          q.v < 2
            ? {
                fileId: t.fileId,
                language: t.language,
                release: t.release,
                downloads: t.downloads,
                hearingImpaired: t.hearingImpaired,
              }
            : t,
        ),
      });
      return;
    }
    const [wz, os] = await Promise.allSettled([wyzieSearch(q), osSearch(q, SEARCH_TIMEOUT_MS)]);
    if (wz.status === 'rejected') console.warn('[subtitles]', (wz.reason as Error).message);
    if (os.status === 'rejected') console.warn('[subtitles]', (os.reason as Error).message);
    if (wz.status === 'rejected' && os.status === 'rejected') throw wz.reason;
    const fromWyzie = wz.status === 'fulfilled' ? wz.value : [];
    const fromOs = os.status === 'fulfilled' ? os.value : [];
    res.json({
      items: [...plainFirst(fromWyzie).slice(0, 12), ...plainFirst(fromOs)].slice(0, 20),
    });
  } catch (e) {
    next(e);
  }
});

async function osFile(fileId: number): Promise<string> {
  const { token, base } = await osSession();
  const r = await upstream(`${base}/download`, {
    method: 'POST',
    headers: osHeaders(token),
    body: JSON.stringify({ file_id: fileId }),
  });
  if (r.status === 406 || r.status === 429) {
    throw new HttpError(429, 'SUBTITLES_QUOTA', 'Daily subtitle download limit reached');
  }
  if (!r.ok) throw new HttpError(502, 'SUBTITLES_UPSTREAM', `OpenSubtitles download failed (${r.status})`);
  const { link } = (await r.json()) as { link?: string };
  if (!link) throw new HttpError(502, 'SUBTITLES_UPSTREAM', 'OpenSubtitles returned no link');
  const file = await upstream(link);
  if (!file.ok) throw new HttpError(502, 'SUBTITLES_UPSTREAM', `Subtitle file fetch failed (${file.status})`);
  return file.text();
}

async function wyzieFile(id: string): Promise<string> {
  const url = wyzieFileUrl(Buffer.from(id.slice('wz.'.length), 'base64url').toString('utf8'));
  if (!url) throw new HttpError(400, 'BAD_SUBTITLE_ID', 'Unknown subtitle id');
  // Whatever the original format (ASS, SUB, …), both players read SRT.
  url.searchParams.set('to', 'srt');
  const r = await upstream(url.toString(), {}, { timeoutMs: 8000, retry: false, name: 'Wyzie Subs' });
  if (r.status === 429 || r.status === 402) {
    throw new HttpError(429, 'SUBTITLES_QUOTA', 'Daily subtitle download limit reached');
  }
  if (!r.ok) throw new HttpError(502, 'SUBTITLES_UPSTREAM', `Wyzie download failed (${r.status})`);
  const text = await r.text();
  if (!text.includes('-->')) {
    throw new HttpError(502, 'SUBTITLES_UPSTREAM', 'Wyzie returned something that is not a subtitle file');
  }
  return text;
}

// Downloads count against the daily quota, so keep what we've fetched.
const fileCache = new Map<string, string>();
const FILE_CACHE_MAX = 200;

/// The subtitle file itself (SRT or VTT text) for an `id` from the search
/// (a bare number is an OpenSubtitles file id, as older clients send).
router.get('/file/:id', async (req, res, next) => {
  try {
    const id = z.string().min(1).max(2048).parse(req.params.id);
    let text = fileCache.get(id);
    if (text === undefined) {
      text = id.startsWith('wz.')
        ? await wyzieFile(id)
        : await osFile(z.coerce.number().int().positive().parse(id));
      if (fileCache.size >= FILE_CACHE_MAX) {
        const oldest = fileCache.keys().next().value;
        if (oldest !== undefined) fileCache.delete(oldest);
      }
      fileCache.set(id, text);
    }
    res.type('text/plain; charset=utf-8').send(text);
  } catch (e) {
    next(e);
  }
});

export default router;
