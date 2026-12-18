import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api/evuddy_api.dart';
import 'state/registration_draft.dart';
import 'theme/evuddy.dart';

class RiderReferralScreen extends StatefulWidget {
  const RiderReferralScreen({super.key});

  @override
  State<RiderReferralScreen> createState() => _RiderReferralScreenState();
}

class _RiderReferralScreenState extends State<RiderReferralScreen> {
  Map<String, dynamic>? data;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final token = await registrationDraft.freshToken();
      if (token == null || token.isEmpty) {
        throw ApiException(
          'Sign in with your rider mobile to view referral rewards.',
        );
      }
      final result = await EvuddyApi.myReferrals(token);
      if (!mounted) return;
      setState(() => data = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _copyLink() async {
    final link = data?['shareUrl']?.toString() ?? '';
    if (link.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Referral link copied. Share it with a new rider.'),
        ),
      );
    }
  }

  Future<void> _share() async {
    final link = data?['shareUrl']?.toString() ?? '';
    if (link.isEmpty) return;
    final message =
        'Join EVUDDY as a new rider using my referral link: $link. Complete KYC and 7 paid ride days to qualify under the referral policy.';
    final uri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(message)}',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'WhatsApp could not be opened. Copy the referral link instead.',
          ),
        ),
      );
    }
  }

  Widget _metric(String label, String value) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE5ECE8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: 1,
              color: Evuddy.muted,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Evuddy.ink,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final referrals =
        (data?['referrals'] as List?)?.whereType<Map>().toList() ?? const [];
    final tiers =
        (data?['tiers'] as List?)?.whereType<Map>().toList() ?? const [];
    final ledger =
        (data?['ledger'] as List?)?.whereType<Map>().toList() ?? const [];
    return Scaffold(
      backgroundColor: const Color(0xFFF4F7F6),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Evuddy.ink,
        elevation: 0,
        title: Text(
          'Rider referrals',
          style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w900),
        ),
        actions: [
          IconButton(
            onPressed: loading ? null : _load,
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _load,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
                children: [
                  Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF101827), Color(0xFF143A2D)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.card_giftcard_rounded,
                          color: Color(0xFF9CF3BE),
                          size: 28,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Invite a new rider. Earn free rental days.',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Your code: ${data?['referralCode'] ?? '—'}',
                          style: GoogleFonts.plusJakartaSans(
                            color: const Color(0xFF9CF3BE),
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'A new rider must complete KYC and onboarding plus seven completed, fully paid ride days. Rewards apply to daily, weekly or monthly rental charges only. Battery swaps, deposits and other charges remain separate. Days are non-cash and non-transferable.',
                          style: GoogleFonts.plusJakartaSans(
                            color: Colors.white70,
                            fontSize: 12,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _copyLink,
                                icon: const Icon(Icons.copy_rounded),
                                label: const Text('Copy link'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF9CF3BE),
                                  foregroundColor: Evuddy.ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _share,
                                icon: const Icon(Icons.share_rounded),
                                label: const Text('Share on WhatsApp'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white54),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _metric(
                        'Approved riders',
                        '${data?['approvedReferrals'] ?? 0}',
                      ),
                      const SizedBox(width: 8),
                      _metric(
                        'Available days',
                        '${data?['availableRewardDays'] ?? 0}',
                      ),
                      const SizedBox(width: 8),
                      _metric(
                        'Days earned',
                        '${data?['lifetimeRewardDays'] ?? 0}',
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _section(
                    'Milestones',
                    Icons.flag_rounded,
                    Column(
                      children: tiers
                          .map(
                            (tier) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(
                                Icons.verified_rounded,
                                color: Evuddy.greenDeep,
                              ),
                              title: Text(
                                '${tier['referrals']} eligible ${tier['referrals'] == 1 ? 'rider' : 'riders'}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              trailing: Text(
                                '${tier['totalDays']} days total',
                                style: GoogleFonts.plusJakartaSans(
                                  fontWeight: FontWeight.w900,
                                  color: Evuddy.greenDeep,
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  _section(
                    'Your referrals',
                    Icons.people_alt_rounded,
                    referrals.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'No referred riders yet. Share your link to get started.',
                            ),
                          )
                        : Column(
                            children: referrals
                                .map(
                                  (item) => ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      '${item['name'] ?? 'Rider'} · ${item['phone'] ?? ''}',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${item['qualifyingPaidDays'] ?? 0} of 7 paid ride days completed',
                                    ),
                                    trailing: Text(
                                      item['status']?.toString() ??
                                          'In Progress',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: Evuddy.greenDeep,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                  ),
                  const SizedBox(height: 14),
                  _section(
                    'Reward activity',
                    Icons.receipt_long_rounded,
                    ledger.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text('No reward activity yet.'),
                          )
                        : Column(
                            children: ledger
                                .map(
                                  (item) => ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      '${item['type']} · ${item['days']} day(s)',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    subtitle: Text(
                                      item['note']?.toString() ?? '',
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _section(String title, IconData icon, Widget child) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0xFFE5ECE8)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: Evuddy.greenDeep),
            const SizedBox(width: 8),
            Text(
              title,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: Evuddy.ink,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}
