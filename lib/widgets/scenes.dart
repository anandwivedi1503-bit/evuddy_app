import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api/partner_pdf.dart';
import '../fleet_calculator_screen.dart';
import '../theme/evuddy.dart';
import '../api/evuddy_api.dart';
import '../services/brand_calendar.dart';
import 'chrome.dart';

const heroPhotos = [
  Evuddy.riderCityAsset,
  Evuddy.riderEveningAsset,
  Evuddy.yellowScooterAsset,
  Evuddy.hubAsset,
];

/// Photo carousel only — Book EV lives in the Rapido-style search bar above.
class RideTodayHero extends StatefulWidget {
  const RideTodayHero({super.key});

  @override
  State<RideTodayHero> createState() => _RideTodayHeroState();
}

class _RideTodayHeroState extends State<RideTodayHero> {
  final page = PageController();
  int index = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted || !page.hasClients || !TickerMode.of(context)) return;
      if (MediaQuery.disableAnimationsOf(context)) return;
      final count = heroPhotos.length +
          (BrandCalendar.instance.campaign?.heroImage.isNotEmpty == true ? 1 : 0);
      page.animateToPage(
        (index + 1) % count,
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final campaign = BrandCalendar.instance.campaign;
    final hasPoster = campaign != null && campaign.heroImage.trim().isNotEmpty;
    if (campaign != null && hasPoster && (campaign.theme == 'christmas' || campaign.theme == 'newyear')) {
      return HolidayCampaignCard(campaign: campaign);
    }
    final count = heroPhotos.length + (hasPoster ? 1 : 0);
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: SizedBox(
            height: 244,
            width: double.infinity,
            child: PageView.builder(
              controller: page,
              onPageChanged: (i) => setState(() => index = i),
              itemCount: count,
              itemBuilder: (context, i) {
                final poster = hasPoster && i == 0;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (poster)
                      Image.network(
                        Uri.parse(EvuddyApi.origin).resolve(campaign!.heroImage).toString(),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Image.asset(heroPhotos.first, fit: BoxFit.cover),
                      )
                    else
                      Image.asset(
                        heroPhotos[(i - (hasPoster ? 1 : 0)) % heroPhotos.length],
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.high,
                      ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x22000000), Color(0xCC071C13)],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 18, right: 18, bottom: 18,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(poster ? 'EVUDDY · SEASONAL' : 'EVUDDY · ELECTRIC RIDES',
                            style: const TextStyle(color: Color(0xFFD9FF62), fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                          const SizedBox(height: 5),
                          Text(poster ? campaign!.welcomeTitle : 'Ride farther. Work your way.',
                            maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(color: Colors.white, fontSize: 25, height: 1.12, fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(count, (i) {
            final on = i == index;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: on ? 16 : 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: on ? Evuddy.green : Evuddy.line,
                borderRadius: BorderRadius.circular(99),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class HolidayCampaignCard extends StatelessWidget {
  const HolidayCampaignCard({super.key, required this.campaign});
  final BrandCampaign campaign;

  @override
  Widget build(BuildContext context) {
    final christmas = campaign.theme == 'christmas';
    final ink = christmas ? const Color(0xFF12392D) : const Color(0xFF202144);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [ink, christmas ? const Color(0xFF20533E) : const Color(0xFF413465)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 2,
              child: Image.network(
                Uri.parse(EvuddyApi.origin).resolve(campaign.heroImage).toString(),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Image.asset(heroPhotos.first, fit: BoxFit.cover),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('EVUDDY · FESTIVE EDITION',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFFFDA91), fontSize: 11,
                      fontWeight: FontWeight.w800, letterSpacing: 1.4)),
                  const SizedBox(height: 8),
                  Text(campaign.welcomeTitle,
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFFFF8E8), fontSize: 28,
                      height: 1.1, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(christmas ? 'A brighter ride this Christmas.' : 'Ride into the new year.',
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFFFDA91), fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(campaign.welcomeBody,
                    style: GoogleFonts.plusJakartaSans(
                      color: const Color(0xFFE4EFE7), fontSize: 13, height: 1.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class OfferAd {
  const OfferAd({
    required this.kicker,
    required this.title,
    required this.body,
    required this.cta,
    required this.colors,
    this.darkText = false,
    this.pdf = true,
    this.highSpeed = false,
  });
  final String kicker;
  final String title;
  final String body;
  final String cta;
  final List<Color> colors;
  final bool darkText;
  final bool pdf;
  final bool highSpeed;
}

const offerAds = [
  OfferAd(
    kicker: 'FLEET PARTNER',
    title: 'Own the fleet.\nWe operate everything.',
    body: 'FOCO · you own the EVs · Evuddy runs riders, GPS and hub OTP',
    cta: 'Fleet calculator',
    colors: [Color(0xFFFFCC00), Color(0xFFFFE566)],
    darkText: true,
  ),
  OfferAd(
    kicker: 'LOW-SPEED  ·  5 SCOOTERS',
    title: '₹3,00,000',
    body: '₹15,000 / month  ·  ₹60,000 per scooter',
    cta: 'Fleet calculator',
    colors: [Color(0xFF14532D), Color(0xFF22C55E)],
  ),
  OfferAd(
    kicker: 'HIGH-SPEED  ·  5 SCOOTERS',
    title: '₹4,50,000',
    body: '₹18,000 / month  ·  ₹90,000 per scooter',
    cta: 'Fleet calculator',
    colors: [Color(0xFF9D174D), Color(0xFFE11D8F)],
    highSpeed: true,
  ),
];

class OfferAdCarousel extends StatefulWidget {
  const OfferAdCarousel({super.key, this.onBook});
  final VoidCallback? onBook;

  @override
  State<OfferAdCarousel> createState() => _OfferAdCarouselState();
}

class _OfferAdCarouselState extends State<OfferAdCarousel> {
  final page = PageController(viewportFraction: 0.92);
  int index = 0;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!page.hasClients) return;
      page.animateToPage(
        (index + 1) % offerAds.length,
        duration: const Duration(milliseconds: 720),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    page.dispose();
    super.dispose();
  }

  void _openCalculator(OfferAd ad) {
    Navigator.push(
      context,
      evuddyRoute(FleetCalculatorScreen(highSpeed: ad.highSpeed)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SizedBox(
          height: 210,
          child: PageView.builder(
            controller: page,
            onPageChanged: (i) => setState(() => index = i),
            itemCount: offerAds.length,
            itemBuilder: (context, i) {
              final ad = offerAds[i];
              final ink = ad.darkText ? const Color(0xFF1C1917) : Colors.white;
              final narrow = MediaQuery.sizeOf(context).width < 380;
              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: GestureDetector(
                  onTap: () => _openCalculator(ad),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: ad.colors,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: ink.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                    child: Text(
                                      ad.kicker,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                        color: ink,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 9,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          ad.title,
                                          maxLines: 2,
                                          style: GoogleFonts.plusJakartaSans(
                                            color: ink,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 20,
                                            height: 1.12,
                                            letterSpacing: -0.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    ad.body,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.plusJakartaSans(
                                      color: ink.withValues(alpha: 0.86),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 11,
                                      height: 1.3,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      GestureDetector(
                                        onTap: () => _openCalculator(ad),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                          decoration: BoxDecoration(
                                            color: ad.darkText ? Colors.black : Colors.white,
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                          child: Text(
                                            ad.cta,
                                            style: GoogleFonts.plusJakartaSans(
                                              color: ad.darkText ? Colors.white : Evuddy.greenDeep,
                                              fontWeight: FontWeight.w800,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (ad.pdf)
                                        GestureDetector(
                                          onTap: shareFleetPartnerPdf,
                                          child: Text(
                                            'PDF',
                                            style: GoogleFonts.plusJakartaSans(
                                              color: ink,
                                              fontWeight: FontWeight.w800,
                                              fontSize: 12,
                                              decoration: TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            SizedBox(
                              width: narrow ? 94 : 116,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: ad.darkText ? 0.55 : 0.18),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Image.asset(
                                    Evuddy.yellowScooterAsset,
                                    fit: BoxFit.contain,
                                    alignment: Alignment.center,
                                    filterQuality: FilterQuality.high,
                                    errorBuilder: (context, error, stackTrace) => Icon(
                                      Icons.electric_scooter_rounded,
                                      size: 42,
                                      color: ink.withValues(alpha: 0.72),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(offerAds.length, (i) {
            final on = i == index;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: on ? 16 : 6,
              height: 6,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              decoration: BoxDecoration(
                color: on ? Evuddy.green : Evuddy.line,
                borderRadius: BorderRadius.circular(99),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class RideSteps extends StatelessWidget {
  const RideSteps({super.key});

  @override
  Widget build(BuildContext context) {
    const steps = [
      (Icons.gps_fixed_rounded, 'Live GPS', 'Every scooter tracked'),
      (Icons.lock_rounded, 'Hub OTP', 'Pickup after first pay'),
      (Icons.credit_card_rounded, 'Razorpay', 'Same checkout as web'),
    ];
    return Row(
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
              decoration: BoxDecoration(
                color: Evuddy.paper,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Evuddy.line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(steps[i].$1, color: Evuddy.greenDeep, size: 22),
                  const SizedBox(height: 10),
                  Text(
                    steps[i].$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    steps[i].$3,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(fontSize: 11, color: Evuddy.muted, height: 1.35),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
