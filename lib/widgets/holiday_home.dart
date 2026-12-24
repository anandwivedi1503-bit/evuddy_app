import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../api/evuddy_api.dart';

bool isHolidayCampaign(BrandCampaign? campaign) =>
    campaign != null && (campaign.theme == 'christmas' || campaign.theme == 'newyear');

Color holidayInk(BrandCampaign campaign) => campaign.theme == 'christmas'
    ? const Color(0xFF79151F) : const Color(0xFF252047);

String holidayPosterAsset(BrandCampaign campaign) => campaign.theme == 'christmas'
    ? 'assets/holiday/christmas.webp' : 'assets/holiday/newyear.webp';

class HolidayHomePoster extends StatelessWidget {
  const HolidayHomePoster({super.key, required this.campaign, required this.onBook});
  final BrandCampaign campaign;
  final VoidCallback onBook;

  @override
  Widget build(BuildContext context) {
    final christmas = campaign.theme == 'christmas';
    final ink = holidayInk(campaign);
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          boxShadow: [BoxShadow(color: ink.withOpacity(.22), blurRadius: 20, offset: const Offset(0, 9))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: ColoredBox(
            color: ink,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1000 / 650,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(holidayPosterAsset(campaign), fit: BoxFit.cover,
                        filterQuality: FilterQuality.high,
                        excludeFromSemantics: true),
                      Positioned(
                        left: 20, top: 18, right: 82,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('EVUDDY FESTIVE EDITION',
                              style: GoogleFonts.plusJakartaSans(
                                color: const Color(0xFFFFDC93), fontSize: 9,
                                letterSpacing: 1.15, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 4),
                            Text(campaign.welcomeTitle,
                              maxLines: 2, overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                color: const Color(0xFFFFF8E8), fontSize: 27,
                                height: 1.03, letterSpacing: -.9, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
                  child: Row(
                    children: [
                      Expanded(child: Text(christmas ? 'Celebrate the season on electric wheels. Explore EVUDDY rental plans.' : 'A fresh year of electric rides.',
                        style: GoogleFonts.plusJakartaSans(color: const Color(0xFFFFE3AC),
                          fontSize: 13, height: 1.3, fontWeight: FontWeight.w700))),
                      const SizedBox(width: 10),
                      TextButton.icon(
                        onPressed: onBook,
                        style: TextButton.styleFrom(
                          backgroundColor: const Color(0xFFFFDA8E),
                          foregroundColor: ink,
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
                        ),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                        label: const Text('Book EV', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HolidayExploreTiles extends StatelessWidget {
  const HolidayExploreTiles({super.key, required this.campaign, required this.onPlans, required this.onHubs});
  final BrandCampaign campaign;
  final VoidCallback onPlans;
  final VoidCallback onHubs;
  @override
  Widget build(BuildContext context) {
    final christmas = campaign.theme == 'christmas';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(christmas ? 'Christmas ride guide' : 'New Year ride guide',
          style: GoogleFonts.plusJakartaSans(fontSize: 20, height: 1.2,
            fontWeight: FontWeight.w800, color: holidayInk(campaign))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _HolidayTile(
            icon: Icons.style_rounded, title: 'Ride plans', detail: 'Compare options',
            background: christmas ? const Color(0xFFDDECDD) : const Color(0xFFE5DDF7),
            ink: holidayInk(campaign), onTap: onPlans)),
          const SizedBox(width: 10),
          Expanded(child: _HolidayTile(
            icon: Icons.location_on_rounded, title: 'Pickup hubs', detail: 'Find a yard',
            background: const Color(0xFFFFE6BC), ink: const Color(0xFF684006), onTap: onHubs)),
        ]),
      ],
    );
  }
}

class _HolidayTile extends StatelessWidget {
  const _HolidayTile({required this.icon, required this.title, required this.detail,
    required this.background, required this.ink, required this.onTap});
  final IconData icon;
  final String title, detail;
  final Color background, ink;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: background, borderRadius: BorderRadius.circular(20),
    child: InkWell(
      onTap: onTap, borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: ink, size: 28),
            const Spacer(),
            Icon(Icons.arrow_outward_rounded, color: ink, size: 17),
          ]),
          const SizedBox(height: 12),
          Text(title, style: GoogleFonts.plusJakartaSans(color: ink, fontSize: 16, fontWeight: FontWeight.w800)),
          Text(detail, style: GoogleFonts.plusJakartaSans(color: ink, fontSize: 11, fontWeight: FontWeight.w600)),
        ]),
      ),
    ),
  );
}

/// Decorative header artwork stays behind the logo and controls.
class HolidayHeaderPainter extends CustomPainter {
  const HolidayHeaderPainter(this.christmas);
  final bool christmas;
  @override
  void paint(Canvas canvas, Size size) {
    final gold = Paint()..color = const Color(0xFFEAC77E)..strokeWidth = 1.3;
    final path = Path()..moveTo(0, 5);
    for (double x = 0; x < size.width; x += 100) {
      path.quadraticBezierTo(x + 50, 29, x + 100, 5);
    }
    canvas.drawPath(path, gold..style = PaintingStyle.stroke);
    gold.style = PaintingStyle.fill;
    for (double x = 12; x < size.width; x += 25) {
      final y = 7 + 10 * math.sin(x * math.pi / 100).abs();
      canvas.drawCircle(Offset(x, y), 2.3, gold);
    }
    final sparkle = Paint()..color = const Color(0x66FFE1A2);
    for (int i = 0; i < 14; i++) {
      final x = (i * 71.0 + 17) % size.width;
      final y = 24.0 + (i * 19 % 41);
      canvas.drawCircle(Offset(x, y), i % 3 == 0 ? 2 : 1, sparkle);
    }
  }
  @override
  bool shouldRepaint(covariant HolidayHeaderPainter oldDelegate) => oldDelegate.christmas != christmas;
}
