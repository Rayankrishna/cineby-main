import 'package:app_web_ui/services/pages/login_page.dart';
import 'package:app_web_ui/services/pages/root_shell.dart';
import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/stores/auth_store.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry, kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Inter (bundled for Android) is under the SIL Open Font License.
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/inter/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Inter'], license);
  });
  // Allow free rotation — phones stay in their natural orientation, tablets
  // and foldables can use landscape so the app fills the screen instead of
  // being letterboxed with black bars on the sides.
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    // Draw behind transparent system bars so the glass header and floating
    // nav can show content scrolling underneath them.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarContrastEnforced: false,
      ),
    );
  }
  await authStore.bootstrap();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final botToastBuilder = BotToastInit();
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Reelix',
      theme: buildAppTheme(),
      color: AppColors.bg,
      scrollBehavior: const _AppScrollBehavior(),
      navigatorObservers: [BotToastNavigatorObserver()],
      builder: (context, child) => botToastBuilder(context, child),
      home: Observer(
        builder:
            (_) =>
                authStore.isAuthenticated
                    ? const RootShell()
                    : const LoginPage(),
      ),
    );
  }
}

/// Desktop browsers: let a mouse drag the horizontal poster rows too. Flutter
/// only drag-scrolls with touch by default, and a vertical wheel can't move a
/// horizontal list, so mouse users couldn't reach the rest of a row.
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    if (kIsWeb) PointerDeviceKind.mouse,
  };
}
