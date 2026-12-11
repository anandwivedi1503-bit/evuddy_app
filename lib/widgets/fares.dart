import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api/evuddy_api.dart';
import '../theme/evuddy.dart';

class FareOffer {
  const FareOffer({
    required this.id,
    required this.label,
    required this.price,
    required this.unit,
    required this.hint,
    this.weeklyPrice,
    this.monthlyPrice,
    this.service,
    this.rentalPlanId,
    this.plan = 'rental',
    this.asset = Evuddy.yellowScooterAsset,
    this.compact = false,
  });

  final String id;
  final String label;
  final String price;
  final String unit;
  final String hint;
  final String? weeklyPrice;
  final String? monthlyPrice;
  final String? service;
  final String? rentalPlanId;
  final String plan;
  final String asset;
  final bool compact;
}

List<FareOffer> get fareOffers => <FareOffer>[
  for (final tier in CatalogRates.rentalTiers)
    FareOffer(
      id: 'Daily',
      label: tier.name,
      price: CatalogRates.inr(tier.daily),
      unit: 'per day',
      hint: tier.swapLabel,
      weeklyPrice: CatalogRates.inr(tier.weekly),
      monthlyPrice: CatalogRates.inr(tier.monthly),
      service: tier.serviceLabel,
      rentalPlanId: tier.id,
      asset: Evuddy.yellowScooterAsset,
    ),
  FareOffer(
    id: 'Hourly',
    label: 'Hourly rental',
    price: CatalogRates.inr(CatalogRates.hourly),
    unit: 'per hour',
    hint: 'Hourly plan is unchanged',
    compact: true,
  ),
  FareOffer(
    id: 'Rent To Own',
    label: 'Rent to Own',
    price: CatalogRates.inr(CatalogRates.rtoDaily),
    unit: 'per day',
    hint: '${CatalogRates.rtoMonths} months · refundable deposit at checkout',
    plan: 'rto',
    compact: true,
  ),
];

class FareGrid extends StatelessWidget {
  const FareGrid({super.key, this.onPick});
  final ValueChanged<FareOffer>? onPick;

  @override
  Widget build(BuildContext context) {
    final offers = fareOffers;
    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: FareCard(offer: offers[0], onTap: onPick),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FareCard(offer: offers[1], onTap: onPick),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: FareCard(offer: offers[2], onTap: onPick),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FareCard(offer: offers[3], onTap: onPick),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FareCard(offer: offers[4], onTap: onPick),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FareCard(offer: offers[5], onTap: onPick),
            ),
          ],
        ),
      ],
    );
  }
}

class FareCard extends StatelessWidget {
  const FareCard({super.key, required this.offer, this.onTap});
  final FareOffer offer;
  final ValueChanged<FareOffer>? onTap;

  @override
  Widget build(BuildContext context) {
    final compact = offer.compact;
    final tierColor = switch (offer.rentalPlanId) {
      'plus' => const Color(0xFF147A55),
      'pro' => const Color(0xFF111B35),
      'prime' => const Color(0xFF8A5A12),
      _ => Evuddy.greenDeep,
    };

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!(offer);
              },
        borderRadius: BorderRadius.circular(20),
        child: Ink(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE6EAE6)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0C0B1F14),
                blurRadius: 16,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: compact
              ? _CompactFare(offer: offer)
              : _TierFare(offer: offer, accent: tierColor),
        ),
      ),
    );
  }
}

class _TierFare extends StatelessWidget {
  const _TierFare({required this.offer, required this.accent});
  final FareOffer offer;
  final Color accent;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        height: 84,
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(accent, Colors.white, .88)!,
              Color.lerp(accent, Colors.white, .97)!,
            ],
          ),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(19)),
        ),
        child: Stack(
          children: [
            Positioned(
              right: 18,
              top: 9,
              child: Icon(
                Icons.electric_scooter_rounded,
                color: accent.withValues(alpha: .20),
                size: 64,
              ),
            ),
            Positioned(
              left: 12,
              top: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .82),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'EVUDDY  ·  ELECTRIC',
                  style: GoogleFonts.plusJakartaSans(
                    color: accent,
                    fontSize: 8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: .55,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              bottom: 10,
              child: Text(
                'A cleaner way across Lucknow',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  color: Evuddy.ink.withValues(alpha: .70),
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              offer.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Evuddy.ink,
              ),
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  offer.price,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 21,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(bottom: 1),
                  child: Text(
                    offer.unit,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Evuddy.muted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            _RateLine(label: 'Week', value: offer.weeklyPrice!),
            const SizedBox(height: 3),
            _RateLine(label: 'Month', value: offer.monthlyPrice!),
            const SizedBox(height: 8),
            Text(
              offer.hint,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                height: 1.25,
                fontWeight: FontWeight.w700,
                color: Evuddy.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              offer.service!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 9,
                fontWeight: FontWeight.w600,
                color: Evuddy.muted,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

class _RateLine extends StatelessWidget {
  const _RateLine({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: Evuddy.muted,
          ),
        ),
      ),
      Text(
        value,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: Evuddy.ink,
        ),
      ),
    ],
  );
}

class _CompactFare extends StatelessWidget {
  const _CompactFare({required this.offer});
  final FareOffer offer;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: const Color(0xFFF4F6F2),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(
            offer.plan == 'rto' ? Icons.key_rounded : Icons.schedule_rounded,
            color: Evuddy.greenDeep,
            size: 20,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                offer.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: Evuddy.ink,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                offer.hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 8,
                  fontWeight: FontWeight.w600,
                  color: Evuddy.muted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              offer.price,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Evuddy.greenDeep,
              ),
            ),
            Text(
              offer.unit,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 8,
                fontWeight: FontWeight.w600,
                color: Evuddy.muted,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
