import 'dart:convert';

import 'package:app_web_ui/services/subtitle_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

List<Caption> parse(String srt) =>
    WebVTTCaptionFile(SubtitleService.instance.srtToVtt(srt)).captions;

void main() {
  test('standard SRT', () {
    final c = parse('1\r\n00:00:01,000 --> 00:00:02,500\r\nHello\r\n\r\n'
        '2\r\n00:00:03,000 --> 00:00:04,000\r\n<i>Two</i>\r\nlines\r\n');
    expect(c.length, 2);
    expect(c[0].start, const Duration(seconds: 1));
    expect(c[0].end, const Duration(milliseconds: 2500));
    expect(c[0].text, 'Hello');
    expect(c[1].text, 'Two\nlines');
  });

  test('loose formatting the old converter broke on', () {
    final c = parse('﻿1\n0:00:01,5-->0:00:02,25  X1:10 X2:20 Y1:5 Y2:6\n'
        '{\\an8}Top\n'
        '2\n00:00:03.000   -->   00:00:04.000\nNo blank line before\n'
        '3\n00:01:05,000 --> 01:02:03,004\n42\n\n\n');
    expect(c.length, 3);
    expect(c[0].start, const Duration(milliseconds: 1500));
    expect(c[0].end, const Duration(milliseconds: 2250));
    expect(c[0].text, 'Top');
    expect(c[1].text, 'No blank line before');
    expect(c[2].end,
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 4));
    expect(c[2].text, '42');
  });

  test('decodes UTF-16 and Latin-1 files', () {
    const srt = '1\n00:00:01,000 --> 00:00:02,000\nCafé\n';
    final le = [0xFF, 0xFE];
    for (final u in srt.codeUnits) {
      le..add(u & 0xFF)..add(u >> 8);
    }
    expect(parse(decodeSubtitleBytes(le)).single.text, 'Café');
    expect(parse(decodeSubtitleBytes(latin1.encode(srt))).single.text, 'Café');
    expect(parse(decodeSubtitleBytes(utf8.encode(srt))).single.text, 'Café');
  });
}
