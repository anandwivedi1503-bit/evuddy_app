import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'api/evuddy_api.dart';
import 'book_ev_screen.dart';
import 'confirm_mobile_screen.dart';
import 'invest_screen.dart';
import 'login_screen.dart';
import 'open_link.dart';
import 'ride_ready_screen.dart';
import 'state/registration_draft.dart';
import 'security_alerts_screen.dart';
import 'submitted_screen.dart';
import 'theme/evuddy.dart';
import 'widgets/chrome.dart';
import 'widgets/fares.dart';
import 'widgets/promo.dart';
import 'widgets/scenes.dart';
import 'widgets/holiday_home.dart';
import 'services/brand_calendar.dart';
import 'package:flutter/services.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _plansKey = GlobalKey();
  final _hubsKey = GlobalKey();
  void _scrollTo(GlobalKey key) {
    final target = key.currentContext;
    if (target != null) {
      Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 450), curve: Curves.easeInOut);
    }
  }
  List<EvuddyHub> hubs = [];
  bool loadingHubs = true;
  @override
  void initState() {
    super.initState();
    riderSessionTick.addListener(_onTick);
    BrandCalendar.instance.addListener(_onTick);
    _load();
    unawaited(_refreshCatalog());
  }

  Future<void> _refreshCatalog() async {
    await EvuddyApi.refreshRentalCatalog();
    if (mounted) setState(() {});
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    riderSessionTick.removeListener(_onTick);
    BrandCalendar.instance.removeListener(_onTick);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final online = await EvuddyApi.health();
      final h = await EvuddyApi.hubs();
      if (registrationDraft.phoneVerified) {
        await registrationDraft.refreshFromServer();
      }
      if (!mounted) return;
      setState(() {
        registrationDraft.apiOnline = online;
        hubs = h;
        loadingHubs = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => loadingHubs = false);
    }
  }

  Future<void> _book({FareOffer? fare}) async {
    if (registrationDraft.phoneVerified && registrationDraft.hasLiveBooking) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Finish your current trip before starting a new booking.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.push(context, evuddyRoute(const RideReadyScreen()));
      return;
    }
    if (registrationDraft.phoneVerified && registrationDraft.canBook) {
      if (fare != null) {
        registrationDraft.chosenPlan = fare.plan;
        registrationDraft.chosenDuration = fare.plan == 'rto'
            ? 'Rent to Own'
            : fare.id;
        registrationDraft.rentalPlanId = fare.rentalPlanId;
        await registrationDraft.persist();
      }
      if (!mounted) return;
      Navigator.push(context, evuddyRoute(const BookEvScreen()));
      return;
    }
    if (fare != null) {
      registrationDraft.chosenPlan = fare.plan;
      registrationDraft.chosenDuration = fare.plan == 'rto'
          ? 'Rent to Own'
          : fare.id;
      registrationDraft.rentalPlanId = fare.rentalPlanId;
      await registrationDraft.persist();
    }
    if (registrationDraft.isPendingKyc) {
      Navigator.push(context, evuddyRoute(const SubmittedScreen()));
      return;
    }
    Navigator.push(context, evuddyRoute(const ConfirmMobileScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final d = registrationDraft;
    final campaign = BrandCalendar.instance.campaign;
    final holiday = isHolidayCampaign(campaign);
    final holidayColor = holiday ? holidayInk(campaign!) : Colors.white;
    return Scaffold(
      backgroundColor: holiday
          ? (campaign!.theme == 'christmas' ? const Color(0xFFFFF5F3) : const Color(0xFFF3F1FA))
          : Colors.white,
      body: RefreshIndicator(
        color: Evuddy.green,
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            SliverAppBar(
              pinned: true,
              backgroundColor: holidayColor,
              elevation: 0,
              toolbarHeight: 72,
              systemOverlayStyle: holiday
                  ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
              flexibleSpace: holiday
                  ? CustomPaint(painter: HolidayHeaderPainter(campaign!.theme == 'christmas'))
                  : null,
              title: holiday
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(30)),
                      child: const EvuddyLogo(height: 36),
                    )
                  : const EvuddyLogo(height: 42),
              centerTitle: true,
              automaticallyImplyLeading: false,
              actions: [
                IconButton(
                  tooltip: 'Call helpdesk',
                  onPressed: dialHelpdesk,
                  icon: Icon(Icons.phone_outlined, color: holiday ? const Color(0xFFFFD994) : Evuddy.ink),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.canBook
                          ? (d.fullName.isEmpty
                                ? 'Welcome back'
                                : 'Hi, ${d.fullName.split(' ').first}')
                          : d.isPendingKyc
                          ? 'KYC with admin'
                          : 'Ride electric today',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 28,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.8,
                        color: Evuddy.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      d.canBook
                          ? 'Approved rider · same Book EV as evuddy.com'
                          : d.isPendingKyc
                          ? 'Admin will unlock Normal booking and Rent to Own after Approve.'
                          : d.phoneVerified
                          ? 'Finish KYC, then book like the website.'
                          : 'New here? Confirm mobile. Already on evuddy.com? Use that number.',
                      style: GoogleFonts.plusJakartaSans(
                        color: Evuddy.muted,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    if (d.hasLiveBooking && d.activeBooking != null) ...[
                      const SizedBox(height: 14),
                      _LiveTripBanner(
                        booking: d.activeBooking!,
                        onOpen: () {
                          Navigator.push(
                            context,
                            evuddyRoute(const RideReadyScreen()),
                          );
                        },
                      ),
                    ],
                    if (holiday) ...[
                      const SizedBox(height: 18),
                      HolidayHomePoster(campaign: campaign!, onBook: () => _book()),
                    ],
                    const SizedBox(height: 18),
                    BookSearchBar(onBook: () => _book()),
                    const SizedBox(height: 16),
                    if (holiday) ...[
                      HolidayExploreTiles(campaign: campaign!,
                        onPlans: () => _scrollTo(_plansKey), onHubs: () => _scrollTo(_hubsKey)),
                      const SizedBox(height: 20),
                    ],
                    if (!holiday) const RideTodayHero(),
                    const SizedBox(height: 18),
                    OfferAdCarousel(onBook: () => _book()),
                    const SizedBox(height: 16),
                    const SizedBox(height: 22),
                    const SizedBox(height: 22),
                    Text(
                      holiday ? 'FESTIVE RIDE PLANS' : 'RIDE PLANS',
                      key: _plansKey,
                      style: holiday ? GoogleFonts.plusJakartaSans(
                        color: holidayColor, fontSize: 16, fontWeight: FontWeight.w800,
                        letterSpacing: 1.1) : Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(height: 10),
                    FareGrid(onPick: (fare) => _book(fare: fare)),
                    const SizedBox(height: 18),
                    if (!d.canBook)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: Text(
                          d.isPendingKyc
                              ? 'Rates above — booking unlocks after admin approves KYC.'
                              : 'Confirm mobile & KYC to book at these rates.',
                          style: GoogleFonts.plusJakartaSans(
                            color: Evuddy.muted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    QuickActions(
                      registerLabel: d.canBook
                          ? 'Account'
                          : (d.isPendingKyc
                                ? 'KYC'
                                : (d.phoneVerified
                                      ? 'Finish KYC'
                                      : 'Register')),
                      onAlerts: () {
                        Navigator.push(
                          context,
                          evuddyRoute(const SecurityAlertsScreen()),
                        );
                      },
                      onRegister: () {
                        if (d.canBook) {
                          registrationDraft.jumpToTab(2);
                          return;
                        }
                        if (d.isPendingKyc) {
                          Navigator.push(
                            context,
                            evuddyRoute(const SubmittedScreen()),
                          );
                          return;
                        }
                        Navigator.push(
                          context,
                          evuddyRoute(const LoginScreen()),
                        );
                      },
                      onInvest: () {
                        Navigator.push(
                          context,
                          evuddyRoute(const InvestScreen()),
                        );
                      },
                      onHelp: dialHelpdesk,
                    ),
                    const SizedBox(height: 18),
                    const TrustStrip(),
                    const SizedBox(height: 22),
                    Text(
                      'NEARBY HUBS',
                      key: _hubsKey,
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const SizedBox(height: 10),
                    if (hubs.isEmpty)
                      SurfaceCard(
                        child: Text(
                          loadingHubs
                              ? 'Finding live yards…'
                              : 'No hub listed yet. Pull down to refresh.',
                        ),
                      )
                    else
                      Column(
                        children: [
                          for (final h in hubs)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: GestureDetector(
                                onTap: () {
                                  registrationDraft.chosenCity = h.city;
                                  registrationDraft.chosenHubId = h.id;
                                  _book();
                                },
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(22),
                                  child: SizedBox(
                                    height: 196,
                                    width: double.infinity,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        Image.asset(
                                          Evuddy.hubAsset,
                                          fit: BoxFit.cover,
                                          alignment: Alignment.center,
                                        ),
                                        const DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [
                                                Color(0x11000000),
                                                Color(0x99071B12),
                                              ],
                                            ),
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            16,
                                            16,
                                            16,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 4,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius:
                                                      BorderRadius.circular(99),
                                                ),
                                                child: Text(
                                                  h.city.toUpperCase(),
                                                  style:
                                                      GoogleFonts.plusJakartaSans(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w800,
                                                        letterSpacing: 0.8,
                                                        color: Evuddy.greenDeep,
                                                      ),
                                                ),
                                              ),
                                              const Spacer(),
                                              Text(
                                                h.name,
                                                style:
                                                    GoogleFonts.plusJakartaSans(
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      fontSize: 22,
                                                      color: Colors.white,
                                                    ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                h.location,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style:
                                                    GoogleFonts.plusJakartaSans(
                                                      color: Colors.white,
                                                      fontSize: 13,
                                                    ),
                                              ),
                                              const SizedBox(height: 10),
                                              Text(
                                                'Book from this hub  →',
                                                style:
                                                    GoogleFonts.plusJakartaSans(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BookSearchBar extends StatelessWidget {
  const BookSearchBar({super.key, required this.onBook});
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onBook,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            color: Evuddy.rapidoYellow,
            boxShadow: const [
              BoxShadow(
                color: Color(0x66FFCC00),
                blurRadius: 22,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Evuddy.ink,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.electric_moped_rounded,
                    color: Evuddy.rapidoYellow,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Book an EV',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color: Evuddy.ink,
                        ),
                      ),
                      Text(
                        'City · hub · scooter · Razorpay',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                          color: Evuddy.ink,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.arrow_forward_rounded, color: Evuddy.ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveTripBanner extends StatelessWidget {
  const _LiveTripBanner({required this.booking, required this.onOpen});
  final RiderBooking booking;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF14532D), Color(0xFF16A34A)],
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            const Icon(Icons.navigation_rounded, color: Colors.white),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    booking.rideStatus == 'In Ride'
                        ? 'Ride in progress'
                        : 'Open booking',
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    booking.rideEndOtp.isNotEmpty
                        ? 'Ride-end OTP ${booking.rideEndOtp}'
                        : booking.hasPickupOtp
                        ? 'Pickup OTP ${booking.pickupOtp}'
                        : booking.bookingId,
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white70,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white),
          ],
        ),
      ),
    );
  }
}
