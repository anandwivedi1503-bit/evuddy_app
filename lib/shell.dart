import 'package:flutter/material.dart';

import 'account_screen.dart';
import 'book_ev_screen.dart';
import 'confirm_mobile_screen.dart';
import 'home_screen.dart';
import 'security_alerts_screen.dart';
import 'services/brand_calendar.dart';
import 'widgets/festive_ribbon.dart';
import 'widgets/holiday_home.dart';
import 'widgets/rider_safety_top_bar.dart';
import 'state/registration_draft.dart';
import 'theme/evuddy.dart';

class RiderShell extends StatefulWidget {
  const RiderShell({super.key, this.startIndex = 0});
  final int startIndex;

  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> with WidgetsBindingObserver {
  late int index;

  @override
  void initState() {
    super.initState();
    index = widget.startIndex;
    if (index < 0 || index > 2) index = 0;
    riderSessionTick.addListener(_onSession);
    WidgetsBinding.instance.addObserver(this);
    if (registrationDraft.phoneVerified) {
      registrationDraft.refreshFromServer();
    }
  }

  void _onSession() {
    if (!mounted) return;
    final jump = registrationDraft.takeTabJump();
    setState(() {
      if (jump != null) index = jump;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      BrandCalendar.instance.refresh();
      if (registrationDraft.phoneVerified) {
        registrationDraft.refreshFromServer();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    riderSessionTick.removeListener(_onSession);
    super.dispose();
  }

  void _select(int i) {
    setState(() => index = i);
    registrationDraft.shellTab = i;
    if (i == 1 && registrationDraft.phoneVerified) {
      registrationDraft.refreshFromServer();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = registrationDraft;
    final bookChild = !session.phoneVerified
        ? const ConfirmMobileScreen()
        : BookEvScreen(
            key: ValueKey('plans-${session.phone}'),
            showBack: false,
          );
    return ListenableBuilder(
      listenable: BrandCalendar.instance,
      builder: (context, _) {
        final ribbon = BrandCalendar.instance.campaign;
        final indicator = ribbon?.accent ?? Evuddy.rapidoYellow;
        final indicatorInk = indicator.computeLuminance() >= 0.179 ? Colors.black : Colors.white;
        return Scaffold(
          backgroundColor: Colors.white,
          body: Column(
            children: [
              if (ribbon != null && !isHolidayCampaign(ribbon) &&
                  (index != 0 || ribbon.heroImage.trim().isEmpty)) ...[
                const SizedBox(height: 4),
                FestiveRibbon(campaign: ribbon),
                const SizedBox(height: 4),
              ],
              Expanded(
                child: IndexedStack(
                  index: index,
                  children: [
                    const HomeScreen(),
                    bookChild,
                    AccountScreen(
                      key: ValueKey('acct-${session.phoneVerified}-${session.phone}'),
                      onLoggedOut: () => setState(() => index = 0),
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RiderSafetyTopBar(
            onOpenAlerts: () {
              Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const SecurityAlertsScreen()),
              );
            },
          ),
          NavigationBar(
            selectedIndex: index,
            onDestinationSelected: _select,
            backgroundColor: Colors.white,
            elevation: 8,
            shadowColor: const Color(0x14000000),
            surfaceTintColor: Colors.white,
            indicatorColor: indicator,
            height: 72,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded, color: indicatorInk),
                label: 'Home',
              ),
              NavigationDestination(
                icon: const Icon(Icons.electric_moped_outlined),
                selectedIcon: Icon(Icons.electric_moped_rounded, color: indicatorInk),
                label: 'Book EV',
              ),
              NavigationDestination(
                icon: const Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(Icons.person_rounded, color: indicatorInk),
                label: 'Account',
              ),
            ],
          ),
            ],
          ),
        );
      },
    );
  }
}
