import 'package:app_web_ui/main.dart';
import 'package:app_web_ui/stores/auth_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    // Tests have no network; use the fallback font instead of fetching.
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('signed-out launch shows the login screen', (tester) async {
    await authStore.bootstrap(); // no saved tokens → stays signed out
    expect(authStore.isAuthenticated, isFalse);

    await tester.pumpWidget(const MyApp());
    await tester.pump();

    expect(find.text('Sign in to continue'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
  });
}
