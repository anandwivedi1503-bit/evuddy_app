import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../api/evuddy_api.dart';
import '../theme/evuddy.dart';

class FestiveRibbon extends StatelessWidget {
  const FestiveRibbon({super.key, required this.campaign});
  final BrandCampaign campaign;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFFFFF), Color(0xFFF2FAF5)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Evuddy.green.withOpacity(0.18)),
        boxShadow: const [
          BoxShadow(color: Color(0x0D0A1134), blurRadius: 20, offset: Offset(0, 7)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (campaign.heroImage.trim().isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(
                Uri.parse(EvuddyApi.origin).resolve(campaign.heroImage).toString(),
                width: double.infinity,
                height: 152,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 14),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 4,
                height: 42,
                margin: const EdgeInsets.only(right: 11, top: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [campaign.accent, Evuddy.green],
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'EVUDDY · SEASONAL NOTE',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.3,
                        color: Evuddy.greenDeep,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      campaign.welcomeTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        color: Evuddy.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (campaign.welcomeBody.trim().isNotEmpty) ...[
            Text(
              campaign.welcomeBody,
              style: GoogleFonts.plusJakartaSans(fontSize: 12, height: 1.45, color: const Color(0xFF526057)),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            campaign.ribbon,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Evuddy.greenDeep,
            ),
          ),
        ],
      ),
    );
  }
}
