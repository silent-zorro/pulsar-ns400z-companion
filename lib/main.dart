import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'features/home/home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: AppColors.surface,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  // Created here, not lazily by the widget tree: when Android restarts the
  // app in the background there is no screen, so nothing would build it
  // and the bike would never reconnect.
  final state = BikeAppState();
  runApp(
    ChangeNotifierProvider.value(
      value: state,
      child: const PulsarCompanionApp(),
    ),
  );
}

class PulsarCompanionApp extends StatelessWidget {
  const PulsarCompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NS400Z Companion',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: const _Gate(),
    );
  }
}

/// Splash while settings load, then onboarding on first launch.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<BikeAppState>();
    final Widget child;
    if (!app.loaded) {
      child = const Scaffold(
        key: ValueKey('splash'),
        body: Center(child: Icon(Icons.two_wheeler, size: 64, color: AppColors.accent)),
      );
    } else if (!app.settings.onboarded) {
      child = const OnboardingScreen(key: ValueKey('onboarding'));
    } else {
      child = const HomeScreen(key: ValueKey('home'));
    }
    return AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: child);
  }
}
