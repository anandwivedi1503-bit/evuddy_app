import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api/evuddy_api.dart';
import 'api/firebase_phone.dart';
import 'services/brand_calendar.dart';
import 'services/security_alert_hub.dart';
import 'services/rider_gps_sync.dart';
import 'services/rider_notifications.dart';
import 'services/trip_countdown_store.dart';
import 'shell.dart';
import 'state/registration_draft.dart';
import 'theme/evuddy.dart';
import 'widgets/holiday_home.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EvuddyFirebase.ensure();
  await registrationDraft.restore();
  await SecurityAlertHub.instance.restore();
  await RiderNotifications.instance.ensureReady();
  await TripCountdownStore.instance.restore();
  await BrandCalendar.instance.start();
  if (!registrationDraft.phoneVerified) {
    await TripCountdownStore.instance.clear();
    await SecurityAlertHub.instance.clearAll();
  } else {
    RiderGpsSync.schedule(registrationDraft.activeBooking);
  }
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Evuddy.rapidoYellow,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const EvuddyApp());
}

class EvuddyApp extends StatelessWidget {
  const EvuddyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BrandCalendar.instance,
      builder: (context, _) {
        final accent = BrandCalendar.instance.campaign?.accent;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Evuddy',
          theme: Evuddy.theme(primaryAccent: accent),
          home: const EvuddySplashScreen(),
        );
      },
    );
  }
}

/// Yellow brand hold → cream canvas with wordmark → home.
class EvuddySplashScreen extends StatefulWidget {
  const EvuddySplashScreen({super.key});

  @override
  State<EvuddySplashScreen> createState() => _EvuddySplashScreenState();
}

class _EvuddySplashScreenState extends State<EvuddySplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _hold;
  late final AnimationController _toWhite;
  late final AnimationController _pulse;
  late final Animation<Color?> _bg;
  late final Animation<double> _logoScale;

  @override
  void initState() {
    super.initState();
    _hold = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    _toWhite = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));
    _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    final campaign = BrandCalendar.instance.campaign;
    final startColor = campaign == null
        ? Evuddy.rapidoYellow
        : Color.lerp(campaign.accent, Colors.white, 0.72)!;
    _bg = ColorTween(begin: startColor, end: Evuddy.wash).animate(
      CurvedAnimation(parent: _toWhite, curve: Curves.easeInOutCubic),
    );
    _logoScale = Tween<double>(begin: 1, end: 1.08).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOutCubic),
    );
    EvuddyApi.health();
    registrationDraft.restore().then((_) {
      if (registrationDraft.phoneVerified) {
        registrationDraft.refreshFromServer();
      }
    });
    _run();
  }

  Future<void> _run() async {
    await _hold.forward();
    if (!mounted) return;
    _pulse.repeat(reverse: true);
    await _toWhite.forward();
    if (!mounted) return;
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: Evuddy.wash,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    if (!mounted) return;
    _go();
  }

  void _go() {
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => const RiderShell(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );
  }

  @override
  void dispose() {
    _hold.dispose();
    _toWhite.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_toWhite, _pulse]),
      builder: (context, _) {
        final color = _bg.value ?? Evuddy.rapidoYellow;
        final campaign = BrandCalendar.instance.campaign;
        if (campaign != null && isHolidayCampaign(campaign)) {
          return Scaffold(
            backgroundColor: holidayInk(campaign),
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const EvuddySplashMark(),
                      const SizedBox(height: 24),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Image.asset(holidayPosterAsset(campaign), fit: BoxFit.contain),
                      ),
                      const SizedBox(height: 20),
                      Text(campaign.welcomeTitle, textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFFFE5B1),
                          fontSize: 26, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
            systemNavigationBarColor: color,
            systemNavigationBarIconBrightness: Brightness.dark,
          ),
          child: Scaffold(
            backgroundColor: color,
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ScaleTransition(scale: _logoScale, child: const EvuddySplashMark()),
                    if (campaign != null) ...[
                      const SizedBox(height: 24),
                      if (campaign.heroImage.trim().isNotEmpty) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Image.network(
                            Uri.parse(EvuddyApi.origin).resolve(campaign.heroImage).toString(),
                            width: 320,
                            height: 130,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Text(
                        campaign.welcomeTitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Evuddy.ink,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
