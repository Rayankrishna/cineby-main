import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:app_web_ui/stores/auth_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  bool _isRegister = false;
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ok =
        _isRegister
            ? await authStore.register(
              name: _name.text.trim(),
              email: _email.text.trim(),
              password: _password.text,
            )
            : await authStore.login(
              email: _email.text.trim(),
              password: _password.text,
            );
    // Success: the root Observer in main.dart will rebuild to MyHomePage.
    if (!ok) return;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AmbientBackground(
        primary: const Alignment(-0.6, -0.75),
        secondary: const Alignment(0.9, 0.85),
        intensity: 1.5,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 32),
              // Keep the form phone-width on tablets and desktop browsers.
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: redHalo(strength: 1.1),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(18),
                          child: Image.asset(
                            'assets/favicon.jpg',
                            width: 72,
                            height: 72,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: Text(
                        _isRegister
                            ? 'Create your account'
                            : 'Welcome to Reelix',
                        key: ValueKey(_isRegister),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.9,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isRegister
                          ? 'Sign up to track your watch progress and lists'
                          : 'Sign in to continue',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 28),
                    Glass(
                      blur: 24,
                      borderRadius: BorderRadius.circular(28),
                      backgroundColor: Colors.black.withValues(alpha: 0.2),
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_isRegister) ...[
                              _GlassField(
                                controller: _name,
                                hint: 'Name',
                                icon: Icons.person_outline_rounded,
                              ),
                              const SizedBox(height: 12),
                            ],
                            _GlassField(
                              controller: _email,
                              hint: 'Email',
                              icon: Icons.mail_outline_rounded,
                              keyboard: TextInputType.emailAddress,
                            ),
                            const SizedBox(height: 12),
                            _GlassField(
                              controller: _password,
                              hint: 'Password',
                              icon: Icons.lock_outline_rounded,
                              obscure: true,
                              onSubmitted: (_) {
                                if (!authStore.isLoading) _submit();
                              },
                            ),
                            const SizedBox(height: 16),
                            Observer(
                              builder: (_) {
                                if (authStore.errorMessage != null) {
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 14),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Padding(
                                          padding: EdgeInsets.only(top: 1),
                                          child: Icon(
                                            Icons.error_outline_rounded,
                                            color: AppColors.accentBright,
                                            size: 16,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            authStore.errorMessage!,
                                            style: const TextStyle(
                                              color: AppColors.accentBright,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            ),
                            Observer(
                              builder: (_) {
                                final loading = authStore.isLoading;
                                return HaloButton(
                                  label: _isRegister ? 'Sign up' : 'Sign in',
                                  height: 52,
                                  fontSize: 15.5,
                                  loading: loading,
                                  onTap: _submit,
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed:
                          () => setState(() => _isRegister = !_isRegister),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text:
                                  _isRegister
                                      ? 'Already have an account? '
                                      : 'New here? ',
                              style: const TextStyle(color: Colors.white60),
                            ),
                            TextSpan(
                              text:
                                  _isRegister ? 'Sign in' : 'Create an account',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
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
    );
  }
}

/// Glass text field that picks up a red halo while focused.
class _GlassField extends StatefulWidget {
  const _GlassField({
    required this.controller,
    required this.hint,
    required this.icon,
    this.obscure = false,
    this.keyboard,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final IconData icon;
  final bool obscure;
  final TextInputType? keyboard;
  final ValueChanged<String>? onSubmitted;

  @override
  State<_GlassField> createState() => _GlassFieldState();
}

class _GlassFieldState extends State<_GlassField> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focused = _focus.hasFocus;
    return Glass(
      blur: 0,
      shadow: false,
      borderRadius: BorderRadius.circular(16),
      fillOpacity: focused ? 1.1 : 0.7,
      backgroundColor: Colors.black.withValues(alpha: 0.18),
      halo: focused,
      haloStrength: 0.6,
      child: TextField(
        controller: widget.controller,
        focusNode: _focus,
        obscureText: widget.obscure,
        keyboardType: widget.keyboard,
        onSubmitted: widget.onSubmitted,
        style: const TextStyle(color: Colors.white, fontSize: 15),
        cursorColor: AppColors.accent,
        decoration: InputDecoration(
          hintText: widget.hint,
          hintStyle: const TextStyle(color: Colors.white38),
          prefixIcon: Icon(
            widget.icon,
            color: focused ? AppColors.accentBright : Colors.white54,
            size: 20,
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
        ),
      ),
    );
  }
}
