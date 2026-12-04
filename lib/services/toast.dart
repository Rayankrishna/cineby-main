import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

void showPlayerHintToast() {
  // The web player has its own source picker and "isn't playing" card, and
  // the toast's layer swallowed clicks on the player's controls while shown.
  if (kIsWeb) return;
  BotToast.showCustomNotification(
    duration: const Duration(seconds: 5),
    align: const Alignment(0, 0.9),
    toastBuilder:
        (cancel) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: Colors.transparent,
                  child: Glass(
                    blur: 24,
                    borderRadius: BorderRadius.circular(18),
                    backgroundColor: AppColors.bg.withValues(alpha: 0.55),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            gradient: AppColors.accentGradient,
                            shape: BoxShape.circle,
                            boxShadow: redHalo(strength: 0.7),
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.info_outline_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            kIsWeb
                                ? 'If the video doesn\'t play, pick another source at the top.'
                                : 'If the video doesn\'t play, close and tap Play again.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              letterSpacing: -0.1,
                              height: 1.35,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: cancel,
                          behavior: HitTestBehavior.opaque,
                          child: const Padding(
                            padding: EdgeInsets.all(2),
                            child: Icon(
                              Icons.close_rounded,
                              color: Colors.white38,
                              size: 16,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
  );
}
