import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'api/evuddy_api.dart';
import 'api/firebase_phone.dart';
import 'api/razorpay_checkout.dart';
import 'battery_evidence_screens.dart';
import 'confirm_mobile_screen.dart';
import 'open_link.dart';
import 'rider_consent.dart';
import 'services/booking_end_schedule.dart';
import 'services/receipt_delivery.dart';
import 'services/rider_gps_sync.dart';
import 'services/rider_notifications.dart';
import 'services/rider_safety_tracker.dart';
import 'services/security_alert_hub.dart';
import 'services/trip_countdown_sync.dart';
import 'services/trip_countdown_store.dart';
import 'services/user_facing_error.dart';
import 'state/registration_draft.dart';
import 'theme/evuddy.dart';
import 'widgets/booking_ui.dart';
import 'widgets/chrome.dart';
import 'widgets/rental_units_stepper.dart';
import 'widgets/scooter_avatar.dart';

class RideReadyScreen extends StatefulWidget {
  const RideReadyScreen({
    super.key,
    this.showBack = true,
    this.startNew = false,
  });
  final bool showBack;

  /// From Normal / Rent to Own — do not reopen the previous booking.
  final bool startNew;

  @override
  State<RideReadyScreen> createState() => _RideReadyScreenState();
}

class _RideReadyScreenState extends State<RideReadyScreen> {
  String duration = registrationDraft.chosenDuration ?? 'Daily';
  String rentalPlanId =
      CatalogRates.rentalTier(registrationDraft.rentalPlanId)?.id ?? 'lite';
  String rentalPaymentMode = 'UPFRONT';

  String _rentalPaymentLabel(String mode) => switch (mode) {
    'DAILY' => 'At the end of each day',
    'PERIOD_END' => 'At the end of each plan period',
    'TERM_END' => 'At the end of the booked term',
    _ => 'At booking',
  };
  int rentalUnits = registrationDraft.rentalUnits;
  int wizard = 2;
  bool? firstRideFree;
  bool _firstRideEligibilityRequested = false;
  List<EvuddyVehicle> vehicles = [];
  List<EvuddyHub> listedHubs = [];
  EvuddyHub? hub;
  EvuddyVehicle? selected;
  RiderBooking? booking;
  bool loading = true;
  bool busy = false;
  String? error;
  String? note;
  final amount = TextEditingController();
  bool _amountEditedByRider = false;
  final help = TextEditingController();
  late final TextEditingController rtoNominee;
  late final TextEditingController rtoGuardian;
  late final TextEditingController rtoEmergency;
  late final TextEditingController rtoAddress;
  late final TextEditingController rtoOccupation;
  String rtoRelation = registrationDraft.rtoNomineeRelation;
  bool rtoAgreed = registrationDraft.rtoAgreed;
  String helpCategory = 'BOOKING_ISSUE';
  int reviewStars = 5;
  int vehicleReviewStars = 5;
  int hubReviewStars = 5;
  bool wouldRecommendReview = true;
  final reviewComment = TextEditingController();
  String? reviewStatus;
  RideReview? savedReview;
  bool _recoverPayAttempted = false;
  String? helpStatus;
  List<SupportTicket> tickets = [];
  Timer? _poll;
  Timer? _ticketPoll;
  Timer? _tokenKeepalive;
  String? _bookingRequestId;
  bool cityWideScooters = false;
  bool bikesHaveMore = false;
  bool loadingMoreBikes = false;
  bool _loadedOlderBikes = false;
  String bikeCursor = '';
  bool _bikeCityWideQuery = false;
  List<BatteryEvidenceRecord> _rideStartEvidence = [];
  List<BatteryEvidenceRecord> _yardReturnEvidence = [];
  String _startEvidenceCheckedFor = '';
  String _returnEvidenceCheckedFor = '';
  bool _startEvidenceLoading = false;
  bool _returnEvidenceLoading = false;

  bool get rental {
    if (registrationDraft.chosenPlan == 'rto') return false;
    if (registrationDraft.chosenPlan == 'rental') return true;
    final mode =
        (booking ?? registrationDraft.activeBooking)?.rentalMode
            .toLowerCase() ??
        '';
    if (mode.contains('own')) return false;
    return true;
  }

  String get rentalMode => rental ? duration : 'Rent To Own';

  String get durationKey => rental ? duration : 'Rent To Own';

  bool get firstRideFreeApplies =>
      rental &&
      firstRideFree == true &&
      const {'Daily', 'Weekly', 'Monthly'}.contains(durationKey);
  bool get firstRideFreeForBooking {
    final saved = booking;
    if (saved == null) return firstRideFreeApplies;
    return saved.firstRideFree &&
        const {'Daily', 'Weekly', 'Monthly'}.contains(saved.rentalMode);
  }

  int get catalogFare {
    final saved = booking;
    if (saved != null &&
        (saved.rateApplied + saved.gstAmount > 0.009 || saved.firstRideFree)) {
      return (saved.rateApplied + saved.gstAmount).round();
    }
    return firstRideFreeApplies
        ? CatalogRates.firstRideFare(
            durationKey,
            units: rentalUnits,
            rentalPlanId: rentalPlanId,
          )
        : CatalogRates.amountForDuration(
            durationKey,
            units: rentalUnits,
            rentalPlanId: rentalPlanId,
          );
  }

  double get catalogSecurityDeposit {
    final savedDeposit = booking?.securityDeposit ?? 0;
    if (savedDeposit > 0.009) return savedDeposit;
    return CatalogRates.securityDeposit.toDouble();
  }

  double get catalogPayable => catalogFare + catalogSecurityDeposit;

  GstSplit get gst => CatalogRates.gstInclusive(catalogFare);

  bool get remainingPay {
    final b = booking;
    if (b == null) return false;
    return b.remainingPayLocked && _remainingCharge(b) > 0.009;
  }

  double _remainingCharge(RiderBooking b) {
    if (b.markedFullyPaid && b.pendingAmount <= 0.009) return 0;
    if (b.due > 0.009) return b.due;
    if (!b.isRemainingPayment && b.paymentDue <= 0.009) {
      return catalogPayable.toDouble();
    }
    return 0;
  }

  double get amountDue {
    final b = booking;
    if (b == null) return catalogPayable.toDouble();
    final due = _remainingCharge(b);
    if (due > 0.009) return due;
    return catalogPayable.toDouble();
  }

  bool get walletCovers {
    final pay = remainingPay
        ? _remainingCharge(booking!)
        : (double.tryParse(amount.text.trim()) ?? amountDue);
    return !registrationDraft.walletStatus.toLowerCase().contains('block') &&
        registrationDraft.walletAvailable + 0.009 >= pay &&
        pay >= 1;
  }

  String _moneyInput(double n) {
    if ((n - n.round()).abs() < 0.009) return n.round().toString();
    return n.toStringAsFixed(2);
  }

  double _firstPaymentMinimum(double total) {
    if (total <= 0.009) return 0;
    if (durationKey == 'Rent To Own') return total;
    return (catalogFare + CatalogRates.minimumSecurityDeposit)
        .clamp(0, total)
        .toDouble();
  }

  void _fillAmount(RiderBooking? b, {bool force = false}) {
    if (_amountEditedByRider && !force) return;
    _amountEditedByRider = false;
    if (b != null && b.isDeferredRental) {
      amount.text = _moneyInput(b.scheduledDue ?? b.securityDepositRequired);
      return;
    }
    if (b != null && b.remainingPayLocked) {
      amount.text = _moneyInput(_remainingCharge(b));
      return;
    }
    final due = b == null ? catalogPayable.toDouble() : _remainingCharge(b);
    final total = due > 0.009 ? due : catalogPayable.toDouble();
    final suggested = b != null && b.receivedAmount > 0.009
        ? b.suggestedPayRupees
        : total;
    amount.text = _moneyInput(suggested > 0.009 ? suggested : total);
  }

  @override
  void initState() {
    super.initState();
    booking = widget.startNew ? null : registrationDraft.activeBooking;
    if (booking != null && (booking!.completed || booking!.cancelled)) {
      booking = null;
    }
    final d = registrationDraft;
    rtoNominee = TextEditingController(text: d.rtoNomineeName);
    rtoGuardian = TextEditingController(text: d.rtoGuardianName);
    rtoEmergency = TextEditingController(text: d.rtoEmergencyPhone);
    rtoAddress = TextEditingController(text: d.rtoAddress);
    rtoOccupation = TextEditingController(text: d.rtoOccupation);
    unawaited(
      EvuddyApi.refreshRentalCatalog().then((_) {
        if (mounted) setState(() {});
      }),
    );
    if (d.rentalUnits > 0) rentalUnits = d.rentalUnits;
    if (!widget.startNew &&
        booking != null &&
        booking!.bookingId.isNotEmpty &&
        !booking!.completed) {
      wizard = 4;
    }
    _load();
    _refreshTickets();
    _ticketPoll = Timer.periodic(const Duration(seconds: 30), (_) {
      _refreshTickets();
    });
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      final b = booking;
      if (b == null) {
        if (wizard == 2) _load(silent: true);
        return;
      }
      if (b.completed) return;
      _load(silent: true);
    });
    _tokenKeepalive = Timer.periodic(const Duration(minutes: 20), (_) {
      registrationDraft.freshToken(force: true);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ticketPoll?.cancel();
    _tokenKeepalive?.cancel();
    amount.dispose();
    help.dispose();
    reviewComment.dispose();
    rtoNominee.dispose();
    rtoGuardian.dispose();
    rtoEmergency.dispose();
    rtoAddress.dispose();
    rtoOccupation.dispose();
    super.dispose();
  }

  bool _reauthOpen = false;

  Future<String?> _token({bool force = true, bool prompt = true}) async {
    final token = await registrationDraft.freshToken(force: force);
    if (token == null || token.isEmpty || EvuddyFirebase.jwtExpired(token)) {
      if (prompt) _askReauth();
      return null;
    }
    return token;
  }

  Future<void> _refreshTickets() async {
    final token = await _token(force: false, prompt: false);
    if (token == null) return;
    try {
      final latest = await EvuddyApi.myTickets(token);
      if (!mounted) return;
      setState(() => tickets = latest);
    } catch (_) {
      // Keep the last successfully loaded ticket state while the network is unavailable.
    }
  }

  Future<T?> _withToken<T>(Future<T> Function(String token) run) async {
    var token = await _token();
    if (token == null) return null;
    try {
      return await run(token);
    } catch (e) {
      if (!registrationDraft.isAuthError(e)) rethrow;
      token = await _token(force: true, prompt: false);
      if (token == null) {
        _askReauth();
        return null;
      }
      try {
        return await run(token);
      } catch (e2) {
        if (registrationDraft.isAuthError(e2)) {
          _askReauth();
          return null;
        }
        rethrow;
      }
    }
  }

  Future<void> _scheduleReminders({
    required String bookingId,
    required String duration,
    required int units,
    required DateTime rideEndsAt,
  }) async {
    try {
      await RiderNotifications.instance.scheduleRentalEndReminder(
        bookingId: bookingId,
        duration: duration,
        units: units,
        rideEndsAt: rideEndsAt,
      );
    } catch (_) {}
  }

  Future<void> _logoutCompletely() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text(
          'You will need OTP on this registered mobile to sign in again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await registrationDraft.logout();
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
  }

  void _askReauth() {
    if (!mounted || _reauthOpen) return;
    _reauthOpen = true;
    setState(() {
      error = 'Firebase session expired after waiting at the yard. Confirm this same registered mobile with OTP — then pay remaining. Booking is kept.';
    });
    registrationDraft.otpGate = 'book';
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(evuddyRoute(const ConfirmMobileScreen())).then((_) {
      _reauthOpen = false;
      if (mounted) _load();
    });
  }

  RiderBooking? _attachMine(RiderBooking? latest) {
    if (latest == null || latest.bookingId.isEmpty) {
      if (!widget.startNew) registrationDraft.applyActiveBooking(null);
      if (widget.startNew &&
          booking != null &&
          booking!.bookingId.isNotEmpty &&
          !booking!.completed) {
        return booking;
      }
      return null;
    }
    if (latest.completed || latest.cancelled) {
      if (widget.startNew) return null;
      registrationDraft.applyActiveBooking(latest);
      return latest;
    }
    if (widget.startNew) {
      final current = booking;
      if (current == null || current.bookingId.isEmpty) return null;
      if (current.bookingId != latest.bookingId) return current;
    }
    registrationDraft.applyActiveBooking(latest);
    return latest;
  }

  RiderBooking? _resolveMine(MineBookings snap) {
    final active = snap.active;
    if (active != null && active.isOpenRide) {
      return _attachMine(active);
    }
    final last = snap.lastCompleted;
    if (last != null && ((last.isPeriodicRental && last.pendingAmount > 0.009) || RiderBooking.isRecentCompleted(last))) {
      final same =
          booking != null &&
          (booking!.mongoId == last.mongoId ||
              booking!.bookingId == last.bookingId);
      if (registrationDraft.dismissedCompleted && !same) {
        return _attachMine(null);
      }
      if (widget.startNew && !same) return null;
      registrationDraft.applyActiveBooking(last);
      return last;
    }
    return _attachMine(active);
  }

  Future<void> _loadReviews(String token, String bookingId) async {
    try {
      final rows = await EvuddyApi.myReviews(token, bookingId: bookingId);
      RideReview? hit;
      for (final row in rows) {
        if (row.bookingId == bookingId) {
          hit = row;
          break;
        }
      }
      if (hit == null) return;
      savedReview = hit;
      reviewStars = hit.stars;
      vehicleReviewStars = hit.vehicleStars;
      hubReviewStars = hit.hubStars;
      wouldRecommendReview = hit.wouldRecommend;
      if (hit.comment.isNotEmpty) reviewComment.text = hit.comment;
    } catch (_) {}
  }

  Future<void> _refreshBatteryEvidence(
    String token,
    RiderBooking value, {
    bool force = false,
  }) async {
    final id = value.bookingId;
    if (id.isEmpty) return;
    if (value.inRide &&
        !_startEvidenceLoading &&
        (force || _startEvidenceCheckedFor != id)) {
      if (mounted) setState(() => _startEvidenceLoading = true);
      try {
        final records = await EvuddyApi.batteryEvidence(
          idToken: token,
          bookingId: id,
          stage: 'RIDE_START',
        );
        if (!mounted) return;
        setState(() {
          if (records.isNotEmpty ||
              _startEvidenceCheckedFor != id ||
              _rideStartEvidence.isEmpty) {
            _rideStartEvidence = records;
          }
          _startEvidenceCheckedFor = id;
          _startEvidenceLoading = false;
        });
      } catch (_) {
        if (mounted) setState(() => _startEvidenceLoading = false);
      }
    }
    if (value.completed &&
        !_returnEvidenceLoading &&
        (force || _returnEvidenceCheckedFor != id)) {
      if (mounted) setState(() => _returnEvidenceLoading = true);
      try {
        final records = await EvuddyApi.batteryEvidence(
          idToken: token,
          bookingId: id,
          stage: 'YARD_RETURN',
        );
        if (!mounted) return;
        setState(() {
          if (records.isNotEmpty ||
              _returnEvidenceCheckedFor != id ||
              _yardReturnEvidence.isEmpty) {
            _yardReturnEvidence = records;
          }
          _returnEvidenceCheckedFor = id;
          _returnEvidenceLoading = false;
        });
      } catch (_) {
        if (mounted) setState(() => _returnEvidenceLoading = false);
      }
    }
  }

  bool _hasRideStartEvidence(RiderBooking value) =>
      _startEvidenceCheckedFor == value.bookingId &&
      _rideStartEvidence.isNotEmpty;

  Future<void> _captureBatteryEvidence(String stage) async {
    final current = booking;
    if (current == null || current.bookingId.isEmpty) return;
    final token = await _token();
    if (token == null || !mounted) return;
    final record = await Navigator.of(context).push<BatteryEvidenceRecord>(
      MaterialPageRoute(
        builder: (_) => BatteryEvidenceCaptureScreen(
          idToken: token,
          bookingId: current.bookingId,
          stage: stage,
        ),
      ),
    );
    if (!mounted || record == null) return;
    setState(() {
      if (stage == 'RIDE_START') {
        _rideStartEvidence = [record];
        _startEvidenceCheckedFor = current.bookingId;
      } else {
        _yardReturnEvidence = [record];
        _returnEvidenceCheckedFor = current.bookingId;
      }
    });
  }

  Future<void> _captureBatterySwap() async {
    final current = booking;
    if (current == null || current.bookingId.isEmpty) return;
    if (!current.canRecordBatterySwap) {
      setState(() {
        error = 'All battery swaps included with this rental plan have been used. Contact EVUDDY support before another swap.';
      });
      return;
    }
    final token = await _token();
    if (token == null || !mounted) return;
    final tier = current.batteryRentalTier;
    final result = await Navigator.of(context).push<BatterySwapSubmission>(
      MaterialPageRoute(
        builder: (_) => BatterySwapCaptureScreen(
          idToken: token,
          bookingId: current.bookingId,
          planName: current.rentalPlanName.isNotEmpty
              ? current.rentalPlanName
              : (tier?.name ?? 'Your rental plan'),
          used: current.batterySwapsUsed,
          included: current.batterySwapAllowance,
          unlimited: current.hasUnlimitedBatterySwaps,
          payPerUse: current.batterySwapsArePayPerUse,
        ),
      ),
    );
    if (!mounted || result == null) return;
    final updated = current.copy(
      batterySwapsUsed: result.used > current.batterySwapsUsed
          ? result.used
          : current.batterySwapsUsed + 1,
    );
    registrationDraft.applyActiveBooking(updated);
    setState(() {
      booking = updated;
      note = result.message;
      error = null;
    });
  }

  Widget _batteryEvidencePrompt({
    required String title,
    required String message,
    required bool checking,
    required VoidCallback onCapture,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFBBF7D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.battery_charging_full_rounded,
                color: Color(0xFF15803D),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              if (checking)
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF475569),
              fontSize: 13,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: checking ? null : onCapture,
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text('Open camera and record'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: const Color(0xFF111827),
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _batteryEvidenceSavedCard(String title, BatteryEvidenceRecord record) {
    Widget thumbnail(String url, IconData fallback) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 62,
          height: 62,
          child: url.isEmpty
              ? ColoredBox(
                  color: const Color(0xFFF1F5F9),
                  child: Icon(fallback, color: Evuddy.muted),
                )
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => ColoredBox(
                    color: const Color(0xFFF1F5F9),
                    child: Icon(fallback, color: Evuddy.muted),
                  ),
                ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD1FAE5)),
      ),
      child: Row(
        children: [
          thumbnail(record.batteryPhotoUrl, Icons.battery_full_rounded),
          const SizedBox(width: 8),
          thumbnail(record.meterPhotoUrl, Icons.speed_rounded),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${record.batteryPercentage.toStringAsFixed(record.batteryPercentage % 1 == 0 ? 0 : 1)}% battery · ${record.odometerKm.toStringAsFixed(record.odometerKm % 1 == 0 ? 0 : 1)} km${record.batteryId.isEmpty ? '' : ' · ${record.batteryId}'}',
                  style: GoogleFonts.plusJakartaSans(
                    color: Evuddy.muted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Photos saved to this booking',
                  style: GoogleFonts.plusJakartaSans(
                    color: const Color(0xFF15803D),
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _batteryRideSection(RiderBooking current) {
    final hasStart = _hasRideStartEvidence(current);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!hasStart)
          _batteryEvidencePrompt(
            title: 'Starting battery photos required',
            message: 'Before a swap or ride-end OTP, record the fitted battery and scooter meter photos with their percentage and kilometre reading.',
            checking: _startEvidenceLoading,
            onCapture: () => _captureBatteryEvidence('RIDE_START'),
          )
        else ...[
          _batteryEvidenceSavedCard(
            'Starting battery record',
            _rideStartEvidence.last,
          ),
          if (!current.isRentToOwn) ...[
            const SizedBox(height: 12),
            _batterySwapSection(current),
          ],
        ],
      ],
    );
  }

  Widget _batterySwapSection(RiderBooking current) {
    final planName = current.rentalPlanName.isNotEmpty
        ? current.rentalPlanName
        : (current.batteryRentalTier?.name ?? 'Your rental plan');
    final unlimited = current.hasUnlimitedBatterySwaps;
    final payPerUse = current.batterySwapsArePayPerUse;
    final included = current.batterySwapAllowance;
    final used = current.batterySwapsUsed;
    final permitted = current.canRecordBatterySwap;
    final subtitle = unlimited
        ? '$planName: unlimited swaps. Record every station visit.'
        : payPerUse
        ? '$planName: record every swap; any applicable charge is reviewed separately.'
        : '$planName: $used of $included included ${included == 1 ? 'swap' : 'swaps'} used.';
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.swap_horiz_rounded, color: Color(0xFF087443)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Battery swap record',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (unlimited)
                const _SwapBadge('UNLIMITED')
              else if (payPerUse)
                const _SwapBadge('PAY PER USE')
              else
                _SwapBadge('$used / $included'),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            subtitle,
            style: GoogleFonts.plusJakartaSans(
              color: Evuddy.muted,
              fontSize: 12,
              height: 1.4,
            ),
          ),
          if (!permitted) ...[
            const SizedBox(height: 10),
            Text(
              'Included swaps are used. Contact EVUDDY support before another swap.',
              style: GoogleFonts.plusJakartaSans(
                color: const Color(0xFF9A3412),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _captureBatterySwap,
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Record a battery swap'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
                foregroundColor: const Color(0xFF087443),
                side: const BorderSide(color: Color(0xFF86EFAC)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _batteryReturnSection(RiderBooking current) {
    final hasReturn =
        _returnEvidenceCheckedFor == current.bookingId &&
        _yardReturnEvidence.isNotEmpty;
    if (hasReturn) {
      return _batteryEvidenceSavedCard(
        'Final yard-return record',
        _yardReturnEvidence.last,
      );
    }
    return _batteryEvidencePrompt(
      title: 'Final yard-return photos required',
      message: 'The yard has taken the scooter and accepted the ride-end OTP. Capture the returned battery and meter so EVUDDY can compare the final reading.',
      checking: _returnEvidenceLoading,
      onCapture: () => _captureBatteryEvidence('YARD_RETURN'),
    );
  }

  Future<void> _maybeRecoverPayment(String token, RiderBooking b) async {
    if (_recoverPayAttempted) return;
    if (b.receivedAmount > 0.009 || b.pendingAmount <= 0.009) return;
    if (!b.isOpenRide) return;
    _recoverPayAttempted = true;
    try {
      final recovered = await EvuddyApi.verifyPayment(
        idToken: token,
        bookingMongoId: b.mongoId,
        recover: true,
      );
      registrationDraft.applyActiveBooking(recovered);
      if (mounted) {
        setState(() {
          booking = recovered;
          note = recovered.message.isNotEmpty
              ? recovered.message
              : 'Payment found on Razorpay and attached to this booking.';
          _fillAmount(recovered, force: true);
        });
      }
    } catch (_) {}
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final city = registrationDraft.chosenCity;
      if (city == null || city.trim().isEmpty) {
        throw ApiException(
          'Choose a service city and pickup hub before browsing scooters.',
        );
      }
      final allHubs = await EvuddyApi.hubs(city: city);
      EvuddyHub? h;
      for (final x in allHubs) {
        if (x.id == registrationDraft.chosenHubId) {
          h = x;
          break;
        }
      }
      var bikePage = await EvuddyApi.vehiclesPage(
        city: city,
        hub: h?.code.isNotEmpty == true ? h!.code : h?.name,
      );
      var cityWideQuery = false;
      if (bikePage.items.isEmpty && h != null && city.trim().isNotEmpty) {
        // Hub-code/name mismatches may occur in legacy records. Retry within the
        // rider's selected service city only; never widen to every operating city.
        bikePage = await EvuddyApi.vehiclesPage(city: city);
        cityWideQuery = true;
      }
      final atHub =
          bikePage.items
              .where((v) => h == null || hubMatches(v.currentHub, h))
              .toList()
            ..sort(
              (a, b) => (b.batteryPercentage ?? -1).compareTo(
                a.batteryPercentage ?? -1,
              ),
            );
      final wide = h == null;

      RiderBooking? mine = booking;
      final token = await _token(force: !silent, prompt: false);
      if (token != null) {
        if (!_firstRideEligibilityRequested) {
          _firstRideEligibilityRequested = true;
          try {
            firstRideFree = await EvuddyApi.firstRideFree(
              idToken: token,
              phone: registrationDraft.phone,
            );
          } catch (_) {
            // Retry before review; the booking API remains authoritative.
          }
        }
        try {
          final snap = await EvuddyApi.fetchMine(token);
          mine = _resolveMine(snap);
          if (mine != null) {
            await _maybeRecoverPayment(token, mine);
            if (mine.completed) {
              await _loadReviews(token, mine.bookingId);
            }
          }
        } catch (_) {
          if (mine != null && !widget.startNew) {
            registrationDraft.applyActiveBooking(mine);
          }
        }
        try {
          tickets = await EvuddyApi.myTickets(token);
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        hub = h;
        listedHubs = allHubs;
        final firstPageIds = atHub.map((vehicle) => vehicle.vehicleId).toSet();
        vehicles = _loadedOlderBikes
            ? [
                ...atHub,
                ...vehicles.where(
                  (vehicle) => !firstPageIds.contains(vehicle.vehicleId),
                ),
              ]
            : atHub;
        cityWideScooters = wide;
        _bikeCityWideQuery = cityWideQuery;
        if (!_loadedOlderBikes) {
          bikeCursor = bikePage.nextCursor;
          bikesHaveMore = bikePage.hasMore;
        }
        if (selected == null ||
            !vehicles.any((v) => v.vehicleId == selected!.vehicleId)) {
          selected = vehicles.isEmpty ? null : vehicles.first;
        }
        final jumpPay =
            mine != null &&
            mine.bookingId.isNotEmpty &&
            !mine.completed &&
            !mine.cancelled &&
            (!widget.startNew ||
                (booking != null && booking!.bookingId == mine.bookingId));
        booking = mine;
        loading = false;
        if (jumpPay) wizard = 4;
        if (mine != null && mine.completed) {
          note = 'Thank you for riding with Evuddy. The yard has taken the scooter back.';
        }
        _fillAmount(mine);
      });
      if (mine != null) {
        RiderGpsSync.schedule(mine);
        if (token != null && (mine.inRide || mine.completed)) {
          unawaited(_refreshBatteryEvidence(token, mine));
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = userFacingError(e);
      });
    }
  }

  Future<void> _loadOlderBikes() async {
    if (loadingMoreBikes || !bikesHaveMore || bikeCursor.isEmpty) return;
    final city = registrationDraft.chosenCity;
    final selectedHub = hub;
    if (city == null || city.trim().isEmpty) {
      setState(
        () => error = 'Choose a service city before loading more scooters.',
      );
      return;
    }
    setState(() => loadingMoreBikes = true);
    try {
      final page = await EvuddyApi.vehiclesPage(
        city: city,
        hub: _bikeCityWideQuery
            ? null
            : (selectedHub?.code.isNotEmpty == true
                  ? selectedHub!.code
                  : selectedHub?.name),
        cursor: bikeCursor,
      );
      if (!mounted) return;
      final atHub = page.items
          .where(
            (vehicle) =>
                selectedHub == null ||
                hubMatches(vehicle.currentHub, selectedHub),
          )
          .toList();
      setState(() {
        final known = vehicles.map((vehicle) => vehicle.vehicleId).toSet();
        vehicles =
            [
              ...vehicles,
              ...atHub.where((vehicle) => !known.contains(vehicle.vehicleId)),
            ]..sort(
              (a, b) => (b.batteryPercentage ?? -1).compareTo(
                a.batteryPercentage ?? -1,
              ),
            );
        bikeCursor = page.nextCursor;
        bikesHaveMore = page.hasMore;
        _loadedOlderBikes = true;
      });
    } catch (e) {
      if (mounted) setState(() => error = userFacingError(e));
    } finally {
      if (mounted) setState(() => loadingMoreBikes = false);
    }
  }

  void _saveRtoDraft() {
    registrationDraft
      ..rtoNomineeName = rtoNominee.text.trim()
      ..rtoNomineeRelation = rtoRelation
      ..rtoGuardianName = rtoGuardian.text.trim()
      ..rtoEmergencyPhone = rtoEmergency.text.replaceAll(RegExp(r'\D'), '')
      ..rtoAddress = rtoAddress.text.trim()
      ..rtoOccupation = rtoOccupation.text.trim()
      ..rtoAgreed = rtoAgreed
      ..persist();
  }

  Future<void> _submitReview() async {
    final id = booking?.bookingId;
    if (id == null || id.isEmpty) return;
    final comment = reviewComment.text.trim();
    if (comment.isNotEmpty && comment.length < 8) {
      setState(
        () => reviewStatus =
            'Write at least 8 characters, or leave the comment empty.',
      );
      return;
    }
    setState(() {
      busy = true;
      reviewStatus = null;
    });
    try {
      final saved = await _withToken(
        (token) => EvuddyApi.submitReview(
          idToken: token,
          bookingId: id,
          stars: reviewStars,
          vehicleStars: vehicleReviewStars,
          hubStars: hubReviewStars,
          comment: comment,
          wouldRecommend: wouldRecommendReview,
        ),
      );
      if (!mounted) return;
      setState(() {
        busy = false;
        savedReview = saved;
        reviewStatus = saved?.status == 'Published'
            ? 'Published on evuddy.com. Thank you.'
            : 'Review saved on evuddy.com. Thank you.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        reviewStatus = e.toString();
      });
    }
  }

  Future<void> _reserve() async {
    final token = await _token();
    final bike = selected;
    final h = hub;
    final d = registrationDraft;
    if (token == null) {
      setState(() => error = 'Verify your mobile before booking.');
      return;
    }
    if (d.riderId == null || d.riderId!.isEmpty) {
      try {
        final looked = await EvuddyApi.lookupRider(
          phone: d.phone,
          idToken: token,
        );
        if (looked.found && looked.riderId != null) {
          d.applyLookup(looked);
        }
      } catch (_) {}
    }
    if (d.riderId == null || d.riderId!.isEmpty) {
      setState(
        () => error = 'Rider profile is missing. Finish KYC, then retry.',
      );
      return;
    }
    if (bike == null) {
      setState(() => error = 'No scooter is listed at this hub right now.');
      return;
    }
    if (h == null) {
      setState(() => error = 'Select a hub on Book EV first.');
      return;
    }
    RtoAgreement? rto;
    if (!rental) {
      _saveRtoDraft();
      rto = registrationDraft.rtoAgreement;
      final rtoError = rto.validationError;
      if (rtoError != null) {
        setState(() => error = rtoError);
        return;
      }
    }
    setState(() {
      busy = true;
      error = null;
      note = null;
    });
    try {
      _bookingRequestId ??=
          '${DateTime.now().microsecondsSinceEpoch}-${d.phone}-${bike.vehicleId}';
      final created = await EvuddyApi.createBooking(
        idToken: token,
        userName: d.fullName.isEmpty ? 'Rider' : d.fullName,
        userPhone: d.phone,
        riderId: d.riderId!,
        vehicleId: bike.vehicleId.isNotEmpty ? bike.vehicleId : bike.id,
        hub: h,
        city: d.chosenCity ?? h.city,
        rentalMode: rentalMode,
        rentalPlanId: rental && duration != 'Hourly' ? rentalPlanId : null,
        rentalPaymentMode: rental && duration != 'Hourly' ? rentalPaymentMode : 'UPFRONT',
        securityDeposit: catalogSecurityDeposit,
        duration: rental ? duration : 'Rent To Own',
        rentalUnits: rental ? rentalUnits : 1,
        referenceBy: d.comingThrough,
        bookingRequestId: _bookingRequestId,
        rto: rto,
      );
      registrationDraft
        ..chosenDuration = duration
        ..rentalPlanId = rentalPlanId
        ..rentalUnits = rentalUnits
        ..applyActiveBooking(created);
      await registrationDraft.persist();
      await TripCountdownStore.instance.clear();
      TripCountdownSync.apply(created);
      if (!mounted) return;
      setState(() {
        booking = created;
        busy = false;
        wizard = 4;
        note = created.message.isEmpty
            ? (created.firstRideFree
                  ? 'First rental fare is free. Refundable deposit: ${CatalogRates.inr(catalogSecurityDeposit)}.'
                  : (rental
                        ? created.isDeferredRental
                            ? 'Scooter reserved. Pay the full refundable deposit (${CatalogRates.inr(catalogSecurityDeposit)}) before pickup. Rent follows your selected ${_rentalPaymentLabel(created.rentalPaymentMode).toLowerCase()} schedule.'
                            : 'Scooter reserved. Pay the full rental fare and refundable deposit to get pickup OTP.'
                        : 'Agreement saved. Pay today’s GST-included fare plus the ${CatalogRates.inr(catalogSecurityDeposit)} refundable deposit in one Razorpay payment.'))
            : created.message;
        _fillAmount(created, force: true);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = userFacingError(e);
      });
    }
  }

  double _payNow(RiderBooking b) {
    if (b.remainingPayLocked) return _remainingCharge(b);
    return double.tryParse(amount.text.trim()) ?? 0;
  }

  Future<void> _pay({bool useWallet = false}) async {
    if (booking == null) {
      setState(() => error = 'Reserve a scooter first.');
      return;
    }
    var b = booking!;
    var token = await _token(force: true);
    if (token == null) return;
    try {
      final latest = await EvuddyApi.myBooking(token);
      if (latest != null && latest.mongoId == b.mongoId) {
        b = latest;
        registrationDraft.applyActiveBooking(latest);
        if (mounted) setState(() => booking = latest);
      }
    } catch (e) {
      if (registrationDraft.isAuthError(e)) {
        _askReauth();
        return;
      }
    }
    if (b.mongoId.isEmpty) {
      setState(() => error = 'Booking id is missing. Refresh, then pay.');
      return;
    }
    final maxDue = _remainingCharge(b) > 0.009
        ? _remainingCharge(b)
        : catalogPayable.toDouble();
    final pay = b.remainingPayLocked ? _remainingCharge(b) : _payNow(b);
    final firstPaymentMinimum = b.isDeferredRental
        ? ((b.scheduledDue ?? b.pickupPaymentTopUp) > 1 ? (b.scheduledDue ?? b.pickupPaymentTopUp) : 1.0)
        : b.remainingPayLocked
        ? 1.0
        : (b.pickupPaymentTopUp > 0.009
              ? b.pickupPaymentTopUp
              : _firstPaymentMinimum(maxDue));
    if (b.remainingPayLocked) {
      amount.text = _moneyInput(pay);
    }
    if (pay < firstPaymentMinimum - 0.009 || pay > maxDue + 0.009) {
      setState(
        () => error = b.isRentToOwn
            ? 'Rent to Own needs today’s full GST-included amount plus deposit in one payment.'
            : 'Enter ${CatalogRates.inr(firstPaymentMinimum)}–${CatalogRates.inr(maxDue)}.',
      );
      return;
    }
    if (useWallet && registrationDraft.walletAvailable + 0.009 < pay) {
      setState(
        () => error =
            'Wallet has ${CatalogRates.inr(registrationDraft.walletAvailable)}. Pay with Razorpay.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
      note = useWallet ? 'Applying wallet…' : 'Creating Razorpay order...';
    });
    try {
      var started = await _withToken(
        (t) => EvuddyApi.startPayment(
          idToken: t,
          bookingMongoId: b.mongoId,
          amountRupees: pay,
          useWallet: useWallet,
        ),
      );
      if (started == null) {
        if (mounted) setState(() => busy = false);
        return;
      }
      token = registrationDraft.firebaseIdToken ?? token;
      final attached = started.booking;
      // If a payment was captured and create-order only attached it to the
      // booking, ask once more for the remaining due like a second
      // Pay remaining tap on evuddy.com.
      if (!useWallet &&
          !started.needsCheckout &&
          attached != null &&
          attached.due > 0.009) {
        final again = await _withToken(
          (t) => EvuddyApi.startPayment(
            idToken: t,
            bookingMongoId: b.mongoId,
            amountRupees: pay,
          ),
        );
        if (again != null && again.needsCheckout) {
          started = again;
        }
      }
      if (!mounted) return;
      Map<String, String>? result;
      RiderBooking? recovered;
      if (!useWallet && started.needsCheckout && started.order != null) {
        setState(() => busy = false);
        if (!mounted) return;
        result = await Navigator.of(context, rootNavigator: true)
            .push<Map<String, String>>(
              evuddyRoute(
                RazorpayCheckoutPage(
                  order: started.order!,
                  bookingId: b.bookingId,
                  contact: registrationDraft.phone,
                  customerName: registrationDraft.fullName,
                  email: registrationDraft.email,
                  rupees: pay,
                  vehicleId: selected?.vehicleId ?? b.vehicleId,
                  bookingMongoId: b.mongoId,
                  idToken: token,
                ),
              ),
            );
        if (result != null && result['cancelled'] == 'true') {
          if (!mounted) return;
          if (attached != null && attached.hasPickupOtp) {
            registrationDraft.applyActiveBooking(attached);
            setState(() {
              booking = attached;
              busy = false;
              error =
                  'Payment cancelled. Pickup OTP is still ${attached.pickupOtp}. Tap Pay remaining to open Razorpay again.';
              note =
                  'Pickup OTP ${attached.pickupOtp}. Tell this to the yard. Remaining ${CatalogRates.inr(attached.due)} must be paid before ride-end OTP.';
              _fillAmount(attached);
            });
            return;
          }
          setState(() {
            busy = false;
            error = 'Payment cancelled. Tap Pay securely with Razorpay again to open GPay / PhonePe / UPI.';
          });
          return;
        }
        if (result != null && result['alreadyPaid'] == 'true') {
          try {
            recovered = await EvuddyApi.myBooking(token);
          } catch (_) {
            recovered = started.booking;
          }
          result = null;
        } else if (result == null || (result['paymentId'] ?? '').isEmpty) {
          try {
            recovered = await EvuddyApi.verifyPayment(
              idToken: token,
              bookingMongoId: b.mongoId,
              recover: true,
            );
            if (!(recovered.hasPickupOtp ||
                recovered.receivedAmount + 0.009 >= pay)) {
              recovered = null;
            }
          } catch (_) {
            recovered = null;
          }
          if (recovered == null &&
              (result == null || (result['paymentId'] ?? '').isEmpty)) {
            if (!mounted) return;
            const closed =
                'Razorpay closed without a payment. Tap Pay securely with Razorpay again and choose GPay, PhonePe, UPI or card.';
            setState(() {
              busy = false;
              error = closed;
            });
            await _payAlert('Payment not completed', closed);
            return;
          }
        }
        setState(() => busy = true);
      }
      RiderBooking verified;
      if (recovered != null) {
        verified = recovered;
      } else if (useWallet ||
          ((started.booking ?? attached) != null &&
              result == null &&
              (started.booking ?? attached)!.due <= 0.009)) {
        verified = (started.booking ?? attached)!;
      } else if ((started.booking ?? attached) != null &&
          result == null &&
          !started.needsCheckout) {
        final leftover = started.booking ?? attached;
        if (!mounted) return;
        setState(() {
          booking = leftover;
          busy = false;
          error = 'Could not open Razorpay. Please try again.';
          note = leftover != null && leftover.hasPickupOtp
              ? 'Pickup OTP ${leftover.pickupOtp}. Remaining ${CatalogRates.inr(leftover.due)} — tap Pay remaining.'
              : null;
          if (leftover != null) _fillAmount(leftover);
        });
        await _payAlert(
          'Razorpay did not open',
          'Could not open Razorpay. Please try again.',
        );
        return;
      } else {
        final paid = await _withToken(
          (t) => EvuddyApi.verifyPayment(
            idToken: t,
            bookingMongoId: b.mongoId,
            orderId: result?['orderId'],
            paymentId: result?['paymentId'],
            signature: result?['signature'],
          ),
        );
        if (paid == null) {
          if (mounted) setState(() => busy = false);
          return;
        }
        verified = paid;
      }
      token = registrationDraft.firebaseIdToken ?? token;
      final snap = await EvuddyApi.fetchMine(token);
      final mine = snap.active ?? snap.lastCompleted;
      if (mine != null) verified = verified.mergedWith(mine);
      registrationDraft.applyActiveBooking(verified);
      if (pay >= 1) {
        final held = verified.securityDepositHeld;
        registrationDraft
          ..depositHeld = held
          ..depositStatus = held > 0.009 ? 'held' : 'none'
          ..depositBookingId = verified.bookingId.isEmpty
              ? b.bookingId
              : verified.bookingId;
      }
      if (useWallet) {
        registrationDraft.walletAvailable =
            (registrationDraft.walletAvailable - pay).clamp(0, 1e12).toDouble();
      }
      if (verified.hasPickupOtp) {
        // Payment handlers already deliver the pickup OTP through the backend.
      }
      var noteText = verified.message;
      if (verified.due > 0.009 &&
          (noteText.toLowerCase().contains('already verified') ||
              noteText.toLowerCase().contains('already captured'))) {
        noteText =
            '₹${verified.receivedAmount.round()} is saved on this booking. Remaining ${CatalogRates.inr(verified.due)} — tap Pay remaining for Razorpay.';
      }
      if (noteText.isEmpty) {
        if (verified.due > 0.009 && verified.hasPickupOtp) {
          noteText =
              'Pickup OTP ${verified.pickupOtp}. Tell this to the yard. Remaining ${CatalogRates.inr(verified.due)} must be paid before ride-end OTP.';
        } else if (verified.hasPickupOtp) {
          noteText =
              'Payment successful. Pickup OTP ${verified.pickupOtp}. Show this at the hub.';
        } else if (verified.due <= 0.009) {
          noteText = 'Remaining is ₹0. Start the ride at the yard, then generate ride-end OTP — same as evuddy.com.';
        } else {
          noteText = useWallet ? 'Wallet payment saved.' : 'Payment saved.';
        }
      }
      if (pay >= 1) {
        final receiptNote = await ReceiptDelivery.sendAfterPayment(
          booking: verified,
          amountRupees: pay,
        );
        noteText = '$noteText\n$receiptNote';
      }
      if (!mounted) return;
      setState(() {
        booking = verified;
        busy = false;
        note = noteText;
        _fillAmount(verified, force: true);
      });
    } catch (e) {
      if (!mounted) return;
      if (registrationDraft.isAuthError(e)) {
        setState(() => busy = false);
        _askReauth();
        return;
      }
      final text = userFacingError(e);
      final normalized = text.toLowerCase();
      final reserveExpired =
          normalized.contains('hold expired') ||
          normalized.contains('booking timed out without payment');
      if (reserveExpired) {
        const message =
            'Your 4-minute scooter hold expired and the scooter was released. Choose an available scooter to start again.';
        registrationDraft.applyActiveBooking(null);
        await registrationDraft.persist();
        await TripCountdownStore.instance.clear();
        _bookingRequestId = null;
        if (mounted) {
          setState(() {
            busy = false;
            booking = null;
            selected = null;
            wizard = 2;
            note = null;
            error = message;
          });
        }
        await _load(silent: true);
        if (!mounted) return;
        registrationDraft.applyActiveBooking(null);
        await registrationDraft.persist();
        setState(() {
          booking = null;
          wizard = 2;
          busy = false;
          note = null;
          error = message;
        });
        return;
      }
      setState(() => busy = false);
      setState(() => error = text);
      await _payAlert('Payment issue', text);
    }
  }

  Future<void> _setCashAtYard(bool cashAtYard) async {
    final current = booking;
    if (current == null || current.bookingId.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
      note = cashAtYard
          ? 'Sending your cash-at-yard request…'
          : 'Switching to online payment…';
    });
    try {
      final response = await _withToken(
        (token) => EvuddyApi.requestCashAtYard(
          idToken: token,
          bookingId: current.bookingId,
          cashAtYard: cashAtYard,
        ),
      );
      if (response == null) {
        if (mounted) setState(() => busy = false);
        return;
      }
      final updated = current.copy(
        cashAtYardRequestedAt: cashAtYard
            ? response['cashAtYardRequestedAt']?.toString() ??
                  DateTime.now().toIso8601String()
            : '',
      );
      registrationDraft.applyActiveBooking(updated);
      await registrationDraft.persist();
      if (!mounted) return;
      setState(() {
        booking = updated;
        busy = false;
        note = response['message']?.toString() ??
            (cashAtYard
                ? 'Cash at the yard requested. The yard manager must record the payment before pickup OTP is issued.'
                : 'Razorpay selected. Continue to secure online checkout.');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = userFacingError(e);
        note = null;
      });
    }
  }

  Future<void> _payAlert(String title, String body) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _bookAnother() async {
    await registrationDraft.startFreshBooking();
    if (!mounted) return;
    registrationDraft.jumpToTab(1);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _handleBack() {
    if (booking == null && wizard == 3) {
      setState(() => wizard = 2);
      return;
    }
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  Future<void> _continueToReview() async {
    selected ??= vehicles.isEmpty ? null : vehicles.first;
    if (selected == null) {
      setState(() => error = 'Select an available scooter first.');
      return;
    }
    if (rental && firstRideFree == null) {
      final token = await _token(force: false, prompt: false);
      if (token == null) {
        setState(() => error = 'Sign in again to confirm your booking price.');
        return;
      }
      try {
        final eligibility = await EvuddyApi.firstRideFree(
          idToken: token,
          phone: registrationDraft.phone,
        );
        if (eligibility == null) {
          throw ApiException('Could not confirm the first-ride price.');
        }
        if (!mounted) return;
        setState(() {
          firstRideFree = eligibility;
          error = null;
          wizard = 3;
        });
        return;
      } catch (e) {
        if (!mounted) return;
        setState(() => error = userFacingError(e));
        return;
      }
    }
    setState(() {
      error = null;
      wizard = 3;
    });
  }

  Future<void> _resendOtp() async {
    final token = await _token();
    final id = booking?.bookingId;
    if (token == null || id == null || id.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await EvuddyApi.notifyPickupOtp(idToken: token, bookingId: id);
      if (!mounted) return;
      setState(() {
        busy = false;
        note = 'OTP SMS requested from evuddy.com.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        error = userFacingError(e);
      });
    }
  }

  Future<bool> _reviewUpdatedRideConsents() async {
    final draft = registrationDraft;
    final agreementCurrent =
        draft.riderAgreementAccepted &&
        draft.riderAgreementVersion == riderAgreementVersion;
    final locationCurrent =
        draft.activeRideLocationConsentAccepted &&
        draft.activeRideLocationConsentVersion ==
            activeRideLocationConsentVersion;
    if (agreementCurrent && locationCurrent) return true;

    var agreeToRiderTerms = agreementCurrent;
    var agreeToRideLocation = locationCurrent;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Before your ride starts'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Rider responsibility agreement',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  const Text(riderAgreementText),
                  const SizedBox(height: 16),
                  const Text(
                    'Active-ride location sharing',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  const Text(activeRideLocationConsentText),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: agreeToRiderTerms,
                    title: const Text(
                      'I accept the rider responsibility agreement.',
                    ),
                    onChanged: (value) =>
                        setDialogState(() => agreeToRiderTerms = value == true),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: agreeToRideLocation,
                    title: const Text(
                      'I consent to phone GPS sharing only during this active ride.',
                    ),
                    onChanged: (value) => setDialogState(
                      () => agreeToRideLocation = value == true,
                    ),
                  ),
                  const Text(
                    'The next system prompt asks for location permission. EVUDDY’s app shares phone GPS with authorized operations during the active ride; sharing stops when the ride ends. Android shows an active location notification. If location is denied or switched off, the ride cannot start. Scooter IoT tracking is separate.',
                    style: TextStyle(fontSize: 12, height: 1.4),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'The agreement text is a draft for EVUDDY counsel review; acceptance does not remove statutory rights or make a rider automatically liable for events outside their control.',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.4,
                      color: Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Not now'),
            ),
            FilledButton(
              onPressed: agreeToRiderTerms && agreeToRideLocation
                  ? () => Navigator.of(dialogContext).pop(true)
                  : null,
              child: const Text('Accept and continue'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true) return false;

    draft
      ..riderAgreementAccepted = true
      ..riderAgreementVersion = riderAgreementVersion
      ..activeRideLocationConsentAccepted = true
      ..activeRideLocationConsentVersion = activeRideLocationConsentVersion;
    await draft.persist();
    return true;
  }

  Future<bool> _confirmRideCustody() async {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Confirm scooter custody'),
            content: const Text(
              'Confirm that you are the registered rider taking this scooter, '
              'and that you will not hand it to another person during this ride.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Confirm and start'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _confirmRentalPeriod() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final confirmed = await _withToken((token) async {
        await EvuddyApi.confirmRentalPeriod(token);
        return true;
      });
      if (confirmed == true && mounted) {
        await _load(silent: true);
        if (mounted) setState(() => note = 'Next rental period confirmed.');
      }
    } catch (reason) {
      if (mounted) setState(() => error = userFacingError(reason));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _ride(bool start) async {
    String? activeRideToken;
    final current = booking;
    if (start && current != null && !current.pickupOtpVerified) {
      setState(
        () => error =
            'Wait for the yard to enter pickup OTP first — same as evuddy.com.',
      );
      return;
    }
    if (!start && current != null && current.isRentToOwn) {
      setState(
        () => error =
            'Rent to Own has no ride-end OTP. The scooter stays with you.',
      );
      return;
    }
    if (!start && current != null && !current.inRide) {
      setState(
        () => error =
            'Start the ride after yard pickup OTP, then generate ride-end OTP.',
      );
      return;
    }
    if (!start && current != null && !current.isPeriodicRental && _remainingCharge(current) > 0.009) {
      setState(
        () => error =
            'Pay remaining ${CatalogRates.inr(_remainingCharge(current))} on Razorpay before ride-end OTP.',
      );
      return;
    }
    if (start) {
      try {
        final accepted = await _reviewUpdatedRideConsents();
        if (!accepted) return;
        final custodyConfirmed = await _confirmRideCustody();
        if (!custodyConfirmed) return;

        final locationReady = await RiderSafetyTracker.instance
            .ensurePermission();
        if (!locationReady) {
          if (mounted) {
            setState(
              () => error = 'Location permission and device location are required to start a tracked rental ride. Turn location on or allow it in App settings, then tap Start ride again.',
            );
          }
          return;
        }

        final consentToken = await registrationDraft.freshToken();
        if (consentToken == null || consentToken.isEmpty) {
          if (mounted) {
            setState(
              () => error = 'Sign in again with your registered phone before starting the ride.',
            );
          }
          return;
        }
        await EvuddyApi.acceptRiderConsents(idToken: consentToken);
        activeRideToken = consentToken;
      } catch (consentError) {
        if (mounted) setState(() => error = userFacingError(consentError));
        return;
      }
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final ended = await _withToken(
        (token) => EvuddyApi.rideAction(
          idToken: token,
          start: start,
          bookingId: booking?.bookingId,
          riderCustodyConfirmed: start,
        ),
      );
      if (ended == null) {
        if (mounted) setState(() => busy = false);
        return;
      }
      RiderBooking? mine = booking;
      try {
        final token = registrationDraft.firebaseIdToken;
        if (token != null) mine = await EvuddyApi.myBooking(token) ?? booking;
      } catch (_) {}
      if (mine != null) {
        mine = mine.copy(
          rideEndOtp: ended.rideEndOtp.isNotEmpty ? ended.rideEndOtp : null,
          rideStatus: ended.rideStatus.isNotEmpty ? ended.rideStatus : null,
          message: ended.message,
          pickupOtp: start ? '' : null,
          pickupOtpVerified: start ? true : null,
        );
        registrationDraft.applyActiveBooking(mine);
      }
      if (!start &&
          registrationDraft.depositHeld > 0 &&
          registrationDraft.depositStatus == 'held') {
        registrationDraft.depositStatus = 'refund_pending';
      }
      if (!mounted) return;
      setState(() {
        booking = mine ?? booking;
        busy = false;
        note = start
            ? 'Ride started. Pay any remaining amount before you return.'
            : (ended.message.isNotEmpty
                  ? ended.message
                  : 'Ride end OTP is ready. Tell this to the yard to return the scooter.');
        _fillAmount(mine ?? booking);
      });
      final active = mine ?? booking;
      final rideToken = start
          ? (activeRideToken ?? await registrationDraft.freshToken())
          : null;
      if (start &&
          active != null &&
          rideToken != null &&
          active.rentalMode != 'Rent To Own') {
        if (active.rentalEndDate != null) {
          await _scheduleReminders(
            bookingId: active.bookingId,
            duration: active.rentalMode,
            units: active.rentalMode == 'Hourly'
                ? active.rentalHours
                : rentalUnits,
            rideEndsAt: active.rentalEndDate!,
          );
        }
        final trackingStarted = await RiderSafetyTracker.instance.start(
          bookingId: active.bookingId,
          idToken: rideToken,
        );
        if (!trackingStarted && mounted) {
          setState(
            () => note = 'Ride started, but phone GPS is paused. Enable location to resume sharing; scooter IoT tracking is separate.',
          );
        }
        await SecurityAlertHub.instance.push(
          title: 'Ride started',
          body: 'Safety GPS is active. You will get a reminder 1 hour before your plan ends.',
          category: 'trip',
          security: true,
        );
        TripCountdownSync.apply(active);
      }
      if (start && active != null && rideToken != null) {
        if (mounted) {
          setState(() {
            _rideStartEvidence = [];
            _startEvidenceCheckedFor = active.bookingId;
            _startEvidenceLoading = false;
          });
          await _captureBatteryEvidence('RIDE_START');
        }
        if (mounted && !_hasRideStartEvidence(active)) {
          setState(() => _startEvidenceCheckedFor = '');
        }
      }
      if (!start) {
        // Generating the end OTP does not close the ride. Keep sharing until
        // the yard verifies the OTP and the server marks the ride completed.
        if (active == null || !active.inRide) {
          await RiderSafetyTracker.instance.stop();
        }
        if (active != null) {
          await RiderNotifications.instance.cancelForBooking(active.bookingId);
          await TripCountdownStore.instance.clear();
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      if (registrationDraft.isAuthError(e)) {
        _askReauth();
        return;
      }
      setState(() => error = e.toString());
    }
  }

  Future<void> _sendHelp() async {
    final text = help.text.trim();
    if (text.length < 10) {
      setState(
        () => helpStatus = 'Describe the issue in at least 10 characters.',
      );
      return;
    }
    final token = await _token();
    final id = booking?.bookingId;
    if (token == null || id == null || id.isEmpty) {
      setState(() => helpStatus = 'Sign in and complete booking first.');
      return;
    }
    setState(() {
      busy = true;
      helpStatus = null;
    });
    try {
      await EvuddyApi.createTicket(
        idToken: token,
        bookingId: id,
        userId: registrationDraft.phone.isNotEmpty
            ? registrationDraft.phone
            : (registrationDraft.riderId ?? 'rider'),
        category: helpCategory,
        description: () {
          final desc = '${booking?.inRide == true ? 'During ride: ' : ''}$text';
          return desc.length > 500 ? desc.substring(0, 500) : desc;
        }(),
      );
      help.clear();
      tickets = await EvuddyApi.myTickets(token);
      if (!mounted) return;
      setState(() {
        busy = false;
        helpStatus = 'Support ticket sent. Hub staff see it on Support.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        helpStatus = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = registrationDraft;
    final b = booking;
    final step = b != null && b.bookingId.isNotEmpty ? 4 : wizard;
    return PopScope<void>(
      canPop: !(b == null && wizard == 3),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && b == null && wizard == 3 && mounted) {
          setState(() => wizard = 2);
        }
      },
      child: BookStage(
        showBack: widget.showBack,
        onBack: _handleBack,
        step: b != null && b.bookingId.isNotEmpty ? null : step,
        of: 4,
        kicker: b != null && b.bookingId.isNotEmpty
            ? (b.completed
                  ? 'RIDE COMPLETE'
                  : b.paymentSettled
                  ? 'BOOKING CONFIRMED'
                  : remainingPay
                  ? 'REMAINING PAYMENT'
                  : 'SECURE PAYMENT')
            : (wizard == 3
                  ? 'BOOKING REVIEW'
                  : (rental ? 'CHOOSE SCOOTER' : 'RENT TO OWN')),
        title: b != null && b.bookingId.isNotEmpty
            ? (b.completed
                  ? 'Thank you for riding with Evuddy'
                  : b.paymentSettled
                  ? "You're booked"
                  : remainingPay
                  ? 'Pay the remaining amount'
                  : 'Complete your payment')
            : (wizard == 3
                  ? 'Review your booking'
                  : (rental
                        ? 'Pick duration and scooter'
                        : '${CatalogRates.rtoMonths}-month ownership')),
        subtitle: b != null && b.bookingId.isNotEmpty
            ? (b.completed
                  ? 'The yard has taken the scooter back. Rate this trip below. Book another ride when you are ready.'
                  : b.paymentSettled
                  ? 'Payment is complete. Use the OTP below at the selected yard — same as evuddy.com/book-bike.'
                  : remainingPay
                  ? (b.hasPickupOtp || b.pickupOtpVerified
                        ? 'Pickup OTP is issued. Razorpay will charge only the remaining due.'
                        : (b.firstRideFree
                              ? 'Deposit paid ${CatalogRates.inr(b.securityDepositCollected)} · pending ${CatalogRates.inr(b.securityDepositPending)}.'
                              : 'Rental payment received. See the balance below.'))
                  : (b.receivedAmount > 0.009 && !b.pickupPaymentMet
                        ? (b.firstRideFree
                              ? 'Deposit paid ${CatalogRates.inr(b.securityDepositCollected)} · pending ${CatalogRates.inr(b.securityDepositPending)}.'
                              : 'Pay the remaining booking amount to unlock pickup OTP.')
                        : (b.receivedAmount > 0.009
                              ? 'Pay any remaining on Razorpay or as cash at the yard before ride-end OTP.'
                              : (b.firstRideFree
                                    ? 'First ride fare is free. Refundable deposit: ₹2,500.'
                                    : 'Pay the rental fare and refundable deposit.'))))
            : (wizard == 3
                  ? (rental && firstRideFree == null
                        ? 'Confirming first-ride eligibility and the scooter deposit before reservation.'
                        : firstRideFreeApplies
                        ? 'First ride fare is free. Refundable deposit: ₹2,500.'
                        : 'GST included fare + refundable deposit. Then Razorpay — same as evuddy.com.')
                  : (rental
                        ? 'Hourly ₹60 · EVUDDY rental tiers from ₹130/day. Choose swaps and service to match your needs.'
                        : '${CatalogRates.inr(CatalogRates.rtoDaily)}/day · ${CatalogRates.rtoMonths} months · refundable deposit chosen at review.')),
        error: error,
        footer: _footer(b),
        children: [
          if (loading) const InfoNote(text: 'Loading live scooters…'),
          if (hub != null)
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${hub!.name} · ${hub!.location}',
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${hub!.city} · ${rental ? duration : "Rent to Own"}',
                    style: GoogleFonts.plusJakartaSans(
                      color: Evuddy.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  EvuddyGhostButton(
                    label: 'Open hub in Maps',
                    onPressed: () => launchMaps(hub!.mapsQuery),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          if (b == null && wizard == 2) ...[
            if (rental)
              DurationRail(
                value: duration,
                rentalPlanId: rentalPlanId,
                onChanged: (v) => setState(() {
                  duration = v;
                  if (v == 'Daily' && rentalPaymentMode == 'PERIOD_END') rentalPaymentMode = 'DAILY';
                  rentalUnits = 1;
                  registrationDraft
                    ..chosenDuration = v
                    ..rentalUnits = 1
                    ..persist();
                  _fillAmount(null, force: true);
                }),
              ),
            if (rental) const SizedBox(height: 12),
            if (rental && duration != 'Hourly') ...[
              DropdownButtonFormField<String>(
                key: ValueKey('$duration-$rentalPaymentMode'),
                initialValue: rentalPaymentMode == 'PERIOD_END' && duration == 'Daily' ? 'DAILY' : rentalPaymentMode,
                decoration: const InputDecoration(labelText: 'Rental payment schedule', border: OutlineInputBorder()),
                items: [
                  const DropdownMenuItem(value: 'UPFRONT', child: Text('At booking')),
                  const DropdownMenuItem(value: 'DAILY', child: Text('At the end of each day')),
                  if (duration != 'Daily') DropdownMenuItem(value: 'PERIOD_END', child: Text('At the end of each ${duration == 'Weekly' ? 'week' : 'month'}')),
                ],
                onChanged: (value) => setState(() {
                  rentalPaymentMode = value ?? 'UPFRONT';
                  _amountEditedByRider = false;
                  _fillAmount(null, force: true);
                }),
              ),
              const SizedBox(height: 8),
              InfoNote(text: rentalPaymentMode == 'UPFRONT'
                ? 'Pay the full rental charge and full refundable deposit before pickup.'
                : 'Pay the full refundable deposit before pickup. Rent is then due ${rentalPaymentMode == 'DAILY' ? 'at each day end' : 'at each plan-period end'}. Early return settles any started period.'),
              const SizedBox(height: 12),
            ],
            if (rental)
              RentalTierSelector(
                duration: duration,
                selectedTierId: rentalPlanId,
                onTierChanged: (tier) => setState(() {
                  rentalPlanId = tier.id;
                  registrationDraft
                    ..chosenPlan = 'rental'
                    ..rentalPlanId = tier.id
                    ..chosenDuration = duration;
                  registrationDraft.persist();
                  _fillAmount(null, force: true);
                }),
              ),
            if (rental) const SizedBox(height: 12),
            if (rental)
              RentalUnitsStepper(
                duration: duration,
                units: rentalUnits,
                rentalPlanId: rentalPlanId,
                firstRideFree: firstRideFreeApplies,
                onChanged: (u) {
                  setState(() {
                    rentalUnits = u;
                    registrationDraft.rentalUnits = u;
                    registrationDraft.persist();
                    _fillAmount(null, force: true);
                  });
                },
              ),
            if (rental) const SizedBox(height: 16),
            const SectionLabel('Live scooters'),
            const SizedBox(height: 10),
            if (!loading && vehicles.isEmpty)
              const InfoNote(
                text: 'No scooters are marked Available at the selected service city or hub. Pull to refresh or ask the yard to check the fleet status.',
              ),
            if (cityWideScooters && vehicles.isNotEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: InfoNote(
                  text: 'Showing every Available scooter in this city. Tap one to book it at its hub — same catalog as evuddy.com/book-bike.',
                ),
              ),
            if (vehicles.isNotEmpty && bikesHaveMore)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: EvuddyGhostButton(
                  label: loadingMoreBikes
                      ? 'Loading scooters…'
                      : 'Load more scooters',
                  onPressed: loadingMoreBikes ? null : _loadOlderBikes,
                ),
              ),
            for (final v in vehicles)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ScooterPickCard(
                  vehicle: v,
                  selected: selected?.vehicleId == v.vehicleId,
                  fareLabel: rental && firstRideFree == null
                      ? 'Confirming first-ride price'
                      : firstRideFreeApplies
                      ? 'First rental day free'
                      : '${CatalogRates.inr(catalogFare)} GST included',
                  onTap: () => setState(() {
                    selected = v;
                    for (final x in listedHubs) {
                      if (hubMatches(v.currentHub, x)) {
                        hub = x;
                        registrationDraft
                          ..chosenHubId = x.id
                          ..chosenCity = x.city.isNotEmpty
                              ? x.city
                              : registrationDraft.chosenCity
                          ..persist();
                        break;
                      }
                    }
                  }),
                ),
              ),
          ],
          if (b == null && wizard == 3) _reviewCard(d),
          if (b != null) ..._bookingCards(b),
          if (note != null) ...[
            const SizedBox(height: 12),
            InfoNote(text: note!),
          ],
        ],
      ),
    );
  }

  Widget _reviewCard(RegistrationDraft d) {
    return Column(
      children: [
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'TOTAL PAYABLE',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 8),
              Text(
                rental && firstRideFree == null
                    ? 'Checking price…'
                    : CatalogRates.inr(catalogPayable),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: Evuddy.greenDeep,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                rental && firstRideFree == null
                    ? 'The server is confirming first-ride eligibility and the scooter deposit.'
                    : firstRideFreeApplies
                    ? 'Your first eligible rental day is free. The refundable deposit target stays at ${CatalogRates.inr(catalogSecurityDeposit)}.'
                    : 'GST is included in the fare. The refundable security deposit is added — same as evuddy.com.',
                style: GoogleFonts.plusJakartaSans(
                  color: Evuddy.muted,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SurfaceCard(
          child: Column(
            children: [
              _ReviewRow('Rider', d.fullName.isEmpty ? 'Rider' : d.fullName),
              _ReviewRow('Rider ID', d.riderId ?? '—'),
              _ReviewRow(
                'Vehicle',
                selected?.vehicleId ?? selected?.registrationNumber ?? '—',
              ),
              _ReviewRow('Model', selected?.vehicleModel ?? '—'),
              _ReviewRow('City', hub?.city ?? d.chosenCity ?? '—'),
              _ReviewRow(
                'Hub',
                hub == null ? '—' : '${hub!.name} (${hub!.code})',
              ),
              _ReviewRow('Mode', rentalMode),
              if (rental && duration != 'Hourly')
                _ReviewRow('Rent payment', _rentalPaymentLabel(rentalPaymentMode)),
              if (rental && duration != 'Hourly')
                _ReviewRow(
                  'EVUDDY plan',
                  CatalogRates.rentalTier(rentalPlanId)?.name ?? 'EVUDDY Lite',
                ),
              if (rental && duration != 'Hourly')
                _ReviewRow(
                  'Plan benefits',
                  '${CatalogRates.rentalTier(rentalPlanId)?.swapLabel ?? ''} · ${CatalogRates.rentalTier(rentalPlanId)?.serviceLabel ?? ''}',
                ),
              if (rental && rentalUnits > 1)
                _ReviewRow(
                  'Plan length',
                  '$rentalUnits ${BookingEndSchedule.unitLabel(duration)}',
                ),
              _ReviewRow(
                firstRideFreeApplies
                    ? 'First standard ride fare (free)'
                    : 'Fare (GST included)',
                CatalogRates.inr(catalogFare),
              ),
              _ReviewRow('Taxable', CatalogRates.inr(gst.taxable)),
              _ReviewRow('CGST 2.5% + SGST 2.5%', CatalogRates.inr(gst.gst)),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7FAF7),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Evuddy.line),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Refundable security deposit',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        CatalogRates.inr(CatalogRates.securityDeposit),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Evuddy.green,
                        ),
                      ),
                      Text(
                        'Returned after the scooter is brought back and cleared.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: Evuddy.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _ReviewRow(
                'Security deposit',
                CatalogRates.inr(catalogSecurityDeposit),
              ),
              _ReviewRow('Total', CatalogRates.inr(catalogPayable)),
            ],
          ),
        ),
        if (!rental) ...[
          const SizedBox(height: 12),
          FormDeck(
            eyebrow: 'Ownership',
            title: 'Rent to Own agreement',
            icon: Icons.assignment_ind_outlined,
            children: [
              EvuddyField(
                label: 'NOMINEE NAME *',
                hint: 'As on Aadhaar',
                controller: rtoNominee,
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              const SectionLabel('Nominee relation'),
              const SizedBox(height: 8),
              ChoicePills(
                options: RtoAgreement.relations,
                value: rtoRelation,
                onChanged: (v) => setState(() => rtoRelation = v),
              ),
              const SizedBox(height: 12),
              EvuddyField(
                label: 'FATHER / GUARDIAN *',
                hint: 'Required by the yard',
                controller: rtoGuardian,
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: 12),
              EvuddyField(
                label: 'EMERGENCY MOBILE *',
                hint: '10-digit number',
                controller: rtoEmergency,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                prefix: const PhonePrefix(),
              ),
              const SizedBox(height: 12),
              EvuddyField(
                label: 'OCCUPATION *',
                hint: 'Work or student',
                controller: rtoOccupation,
              ),
              const SizedBox(height: 12),
              EvuddyField(
                label: 'PERMANENT ADDRESS *',
                hint: 'House, street, city — at least 12 characters',
                controller: rtoAddress,
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: rtoAgreed,
                onChanged: (v) => setState(() {
                  rtoAgreed = v;
                  _saveRtoDraft();
                }),
                title: Text(
                  'I accept the ${CatalogRates.rtoMonths}-month Rent to Own ownership agreement, same as evuddy.com.',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  String _hubLabel(RiderBooking b) {
    if (hub != null && hub!.name.isNotEmpty) return hub!.name;
    if (b.pickupHubName.isNotEmpty) return b.pickupHubName;
    if (b.startHub.isNotEmpty) return b.startHub;
    return 'the yard';
  }

  Widget _ledgerTile(String label, String value, Color tone) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: tone.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: GoogleFonts.plusJakartaSans(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                color: Evuddy.muted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: tone,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _bookingCards(RiderBooking b) {
    final due = _remainingCharge(b);
    final payable = b.paymentDue > 0.009
        ? b.paymentDue
        : (catalogPayable.toDouble() > 0
              ? catalogPayable.toDouble()
              : due + b.receivedAmount);
    final pendingDisplay = due > 0.009 ? due : 0.0;
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF052E16), Color(0xFF16A34A)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              due > 0.009 ? 'AMOUNT DUE' : 'PAID',
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white70,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.6,
                fontSize: 11,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              CatalogRates.inr(due > 0.009 ? due : b.receivedAmount),
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white,
                fontSize: 42,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.4,
                height: 1,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${b.bookingId} · ${b.rideStatus.isEmpty ? "Reserved" : b.rideStatus}',
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Paid ${CatalogRates.inr(b.receivedAmount)} · ${b.paidWithCash ? "Cash at yard" : (b.paymentMode.isEmpty ? "Razorpay UPI / card" : b.paymentMode)}',
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white70,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF0FDF4),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFBBF7D0)),
        ),
        child: Text(
          'Security deposit target ${CatalogRates.inr(b.securityDepositRequired)} · collected ${CatalogRates.inr(b.securityDepositCollected)} · pending ${CatalogRates.inr(b.securityDepositPending)}',
          style: GoogleFonts.plusJakartaSans(
            color: const Color(0xFF14532D),
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      if (b.referralRewardDaysApplied > 0.001) ...[
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF3),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFBBF7D0)),
          ),
          child: Text(
            '${b.referralRewardDaysApplied.toStringAsFixed(2)} referral free rental day(s) applied · ${CatalogRates.inr(b.referralRentalDiscountAmount)} off rent. Deposit, battery swaps and other charges remain separate.',
            style: GoogleFonts.plusJakartaSans(
              color: const Color(0xFF14532D),
              fontSize: 12,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          ),
        ),
      ],
      if (b.receivedAmount > 0.009) ...[
        const SizedBox(height: 12),
        Row(
          children: [
            _ledgerTile(
              'Total',
              CatalogRates.inr(payable),
              const Color(0xFF16A34A),
            ),
            const SizedBox(width: 8),
            _ledgerTile(
              'Paid',
              CatalogRates.inr(b.receivedAmount),
              const Color(0xFF16A34A),
            ),
            const SizedBox(width: 8),
            _ledgerTile(
              'Pending',
              CatalogRates.inr(pendingDisplay),
              const Color(0xFFF59E0B),
            ),
          ],
        ),
      ],
      if (!b.completed && b.receivedAmount > 0.009) ...[
        if (b.hasPickupOtp && b.pickupPaymentMet && !b.pickupOtpVerified) ...[
          const SizedBox(height: 12),
          OtpReveal(
            label: 'PICKUP OTP — tell this to the yard',
            code: b.pickupOtp,
            hint:
                'Tell this OTP at ${_hubLabel(b)}. After the yard saves it, swipe Ride started below.',
          ),
          const SizedBox(height: 8),
          EvuddyGhostButton(
            label: 'Resend pickup OTP SMS',
            onPressed: busy ? null : _resendOtp,
          ),
        ] else if (b.pickupOtpVerified && b.pickupPaymentMet && !b.inRide) ...[
          const SizedBox(height: 12),
          const InfoNote(
            text: 'The yard confirmed your pickup OTP. Confirm the scooter is physically unlocked with the yard, then slide to start your ride.',
          ),
        ] else if (b.receivedAmount > 0.009 && !b.pickupPaymentMet) ...[
          const SizedBox(height: 12),
          InfoNote(
            text: b.firstRideFree
                ? 'Deposit paid: ${CatalogRates.inr(b.securityDepositCollected)} · pending: ${CatalogRates.inr(b.securityDepositPending)}.'
                : 'Pay the remaining booking amount to unlock pickup OTP.',
          ),
        ] else if (!b.hasPickupOtp &&
            !b.pickupOtpVerified &&
            b.receivedAmount > 0.009) ...[
          const SizedBox(height: 12),
          const InfoNote(
            text: 'Pickup OTP is issued after the required booking payment is recorded.',
          ),
        ],
        if (b.pickupOtpVerified && b.pickupPaymentMet && !b.inRide) ...[
          const SizedBox(height: 12),
          RideSwipeBar(
            label: 'Slide to start ride',
            hint: 'Yard has saved your pickup OTP. Slide to mark the ride as started.',
            busy: busy,
            onConfirm: () => _ride(true),
          ),
        ],
        if (b.inRide && due > 0.009) ...[
          const SizedBox(height: 12),
          InfoNote(
            text: b.isPeriodicRental
                ? 'Due now: ${CatalogRates.inr(b.scheduledDue ?? 0)}. Pay each period when due. You can return the scooter at the yard; started periods are settled on return.'
                : b.isRentToOwn
                ? 'Today’s Rent to Own ${CatalogRates.inr(due)} (GST included) is due. Pay here or as cash at the yard. Keep the scooter — no ride-end OTP.'
                : 'Remaining ${CatalogRates.inr(due)} must be paid here or as cash at the yard before you can swipe Ride end. Paying remaining does not create the OTP yet.',
          ),
        ],
        if (b.inRide && b.isPeriodicRental && b.rentalContinuationRequired &&
            (b.scheduledDue ?? 0) <= 0.009) ...[
          const SizedBox(height: 12),
          EvuddyButton(sun: true, label: 'Confirm next rental period',
            onPressed: busy ? null : _confirmRentalPeriod),
        ],
        if (b.rideEndOtp.isNotEmpty) ...[
          const SizedBox(height: 12),
          OtpReveal(
            label: 'RIDE END OTP — tell this to the yard on return',
            code: b.rideEndOtp,
            hint: 'Same as pickup: you generate it, the yard enters it, then the scooter is taken in.',
          ),
          const SizedBox(height: 8),
          EvuddyGhostButton(
            label: 'Resend OTP SMS',
            onPressed: busy ? null : _resendOtp,
          ),
        ] else if (b.inRide &&
            (due <= 0.009 || b.isPeriodicRental) &&
            !b.isRentToOwn) ...[
          const SizedBox(height: 12),
          RideSwipeBar(
            label: 'Slide to end ride',
            hint: !_hasRideStartEvidence(b)
                ? 'Starting battery photos are missing. You can still return the scooter; the yard must record final return evidence and the missing start check will be flagged for review.'
                : b.isPeriodicRental
                    ? 'At the yard, slide to generate the return OTP. Used periods are settled on return.'
                    : 'Remaining is ₹0. You are at the yard. Slide to generate ride-end OTP.',
            busy: busy,
            onConfirm: () => _ride(false),
          ),
        ] else if (b.inRide && b.isRentToOwn && due <= 0.009) ...[
          const SizedBox(height: 12),
          const InfoNote(
            text: 'Today’s Rent to Own day is paid. Keep the scooter. Tomorrow’s GST-included fare will appear here when due. No ride-end OTP.',
          ),
        ],
      ] else if (!b.completed && b.receivedAmount <= 0.009) ...[
        const SizedBox(height: 12),
        InfoNote(
          text: b.firstRideFree
              ? 'First ride fare is free. Refundable deposit: ${CatalogRates.inr(b.securityDepositRequired)}.'
              : 'Pay the rental fare and refundable deposit to get pickup OTP.',
        ),
      ],
      if (b.inRide) ...[const SizedBox(height: 14), _batteryRideSection(b)],
      if (b.completed) ...[
        const SizedBox(height: 12),
        if (b.isPeriodicRental && b.pendingAmount > 0.009) ...[
          InfoNote(text: 'The yard accepted the scooter. Return balance: ${CatalogRates.inr(b.pendingAmount)}. Deposit refund is reviewed after settlement.'),
          const SizedBox(height: 12),
        ],
        _ThankYouCard(booking: b, depositLabel: registrationDraft.depositLabel),
        if (!b.isRentToOwn) ...[
          const SizedBox(height: 12),
          _batteryReturnSection(b),
        ],
        const SizedBox(height: 12),
        _RideReviewPanel(
          saved: savedReview,
          busy: busy,
          reviewStars: reviewStars,
          vehicleStars: vehicleReviewStars,
          hubStars: hubReviewStars,
          wouldRecommend: wouldRecommendReview,
          comment: reviewComment,
          status: reviewStatus,
          onOverall: (n) => setState(() => reviewStars = n),
          onVehicle: (n) => setState(() => vehicleReviewStars = n),
          onHub: (n) => setState(() => hubReviewStars = n),
          onRecommend: (v) => setState(() => wouldRecommendReview = v),
          onSubmit: _submitReview,
        ),
      ],
      if (!b.completed && (b.due > 0.009 || remainingPay)) ...[
        const SizedBox(height: 16),
        if (b.isDeferredRental) ...[
          InfoNote(text: '${_rentalPaymentLabel(b.rentalPaymentMode)} · Due now ${CatalogRates.inr(b.scheduledDue ?? 0)} · Contract balance ${CatalogRates.inr(b.due)}.${b.nextRentalDueAt.isNotEmpty ? ' Next scheduled payment: ${DateTime.tryParse(b.nextRentalDueAt)?.toLocal() ?? b.nextRentalDueAt}.' : ''}'),
          const SizedBox(height: 8),
        ],
        if (remainingPay)
          SurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'REMAINING DUE',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  CatalogRates.inr(_remainingCharge(b)),
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 32,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  b.isRentToOwn
                      ? 'Rent to Own must be paid in full. Razorpay UPI or card — same as evuddy.com.'
                      : 'Remaining due only. This is the amount Razorpay will charge now.',
                  style: GoogleFonts.plusJakartaSans(
                    color: Evuddy.muted,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          )
        else
          EvuddyField(
            label: 'PAY AMOUNT',
            hint: b.isDeferredRental ? 'Scheduled amount due now' : 'Enter payment amount',
            controller: amount,
            readOnly: b.isDeferredRental,
            onChanged: (_) => setState(() => _amountEditedByRider = true),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
          ),
      ],
      if (b.bookingId.isNotEmpty) ...[
        const SizedBox(height: 18),
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Need help with this booking?',
                style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Unlock, breakdown, battery or payment. Hub staff see it immediately.',
                style: GoogleFonts.plusJakartaSans(
                  color: Evuddy.muted,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: helpCategory,
                items: const [
                  DropdownMenuItem(
                    value: 'BOOKING_ISSUE',
                    child: Text('Booking / general'),
                  ),
                  DropdownMenuItem(
                    value: 'UNLOCK_ISSUE',
                    child: Text('Unlock / pickup OTP'),
                  ),
                  DropdownMenuItem(
                    value: 'VEHICLE_BREAKDOWN',
                    child: Text('Scooter breakdown'),
                  ),
                  DropdownMenuItem(
                    value: 'BATTERY_ISSUE',
                    child: Text('Battery / range'),
                  ),
                  DropdownMenuItem(
                    value: 'PAYMENT_ISSUE',
                    child: Text('Payment'),
                  ),
                  DropdownMenuItem(
                    value: 'OVERCHARGING',
                    child: Text('Overcharging'),
                  ),
                  DropdownMenuItem(
                    value: 'REFUND_REQUEST',
                    child: Text('Deposit refund'),
                  ),
                  DropdownMenuItem(value: 'OTHER', child: Text('Other')),
                ],
                onChanged: (v) =>
                    setState(() => helpCategory = v ?? 'BOOKING_ISSUE'),
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: help,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText:
                      'What happened? Example: scooter stopped, battery died…',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              EvuddyGhostButton(
                label: 'Send to support',
                onPressed: busy ? null : _sendHelp,
              ),
              if (helpStatus != null) ...[
                const SizedBox(height: 8),
                Text(
                  helpStatus!,
                  style: GoogleFonts.plusJakartaSans(fontSize: 13),
                ),
              ],
              for (final t in tickets.take(5))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${t.ticketId} · ${t.status} · ${t.category}',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          color: Evuddy.muted,
                        ),
                      ),
                      if (t.adminRemarks.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Support reply: ${t.adminRemarks}',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _footer(RiderBooking? b) {
    if (busy) {
      return const EvuddyButton(
        sun: true,
        label: 'Working…',
        onPressed: null,
        busy: true,
      );
    }
    if (b == null) {
      if (wizard == 3) {
        return Column(
          children: [
            EvuddyButton(
              sun: true,
              label: 'Reserve scooter',
              onPressed: () {
                if (!rental) _saveRtoDraft();
                _reserve();
              },
            ),
            const SizedBox(height: 8),
            EvuddyGhostButton(
              label: 'Back',
              onPressed: () => setState(() => wizard = 2),
            ),
          ],
        );
      }
      if (vehicles.isEmpty) {
        return EvuddyButton(
          sun: true,
          label: 'Refresh scooters',
          icon: Icons.refresh_rounded,
          onPressed: _load,
        );
      }
      return EvuddyButton(
        sun: true,
        label: 'Continue to review',
        onPressed: _continueToReview,
      );
    }
    if (b.completed) {
      return Column(
        children: [
          if (b.isPeriodicRental && b.pendingAmount > 0.009) ...[
            EvuddyButton(sun: true, label: 'Pay return balance ${CatalogRates.inr(b.pendingAmount)}', onPressed: () => _pay()),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: EvuddyButton(
                  sun: true,
                  label: 'Book another ride',
                  onPressed: _bookAnother,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: EvuddyGhostButton(
                  label: 'Log out',
                  onPressed: _logoutCompletely,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          EvuddyGhostButton(label: 'Refresh this booking', onPressed: _load),
        ],
      );
    }
    final cashDueNow = b.isDeferredRental
        ? (b.scheduledDue ?? 0)
        : (b.pendingAmount > 0.009 ? b.pendingAmount : b.due);
    final payDue = b.isDeferredRental
        ? (b.scheduledDue ?? 0) > 0.009 || (_amountEditedByRider && (double.tryParse(amount.text) ?? 0) > 0)
        : b.due > 0.009 || remainingPay;
    return Column(
      children: [
        if (b.hasPickupOtp && !b.pickupOtpVerified) ...[
          const SizedBox(height: 8),
          EvuddyGhostButton(
            label: 'Resend pickup OTP SMS',
            onPressed: _resendOtp,
          ),
          const SizedBox(height: 8),
          EvuddyGhostButton(
            label: 'Refresh after yard confirms OTP',
            onPressed: _load,
          ),
        ],
        if (error != null && error!.isNotEmpty) ...[
          InfoNote(text: error!),
          const SizedBox(height: 8),
        ],
        if (payDue) ...[
          if (b.cashAtYardRequestedAt.isNotEmpty) ...[
            InfoNote(
              text:
                  'Cash at yard requested for ${CatalogRates.inr(cashDueNow)}. This is not marked paid yet. The yard manager must record the cash before pickup OTP can be issued.',
            ),
            const SizedBox(height: 8),
            EvuddyGhostButton(
              label: 'Use Razorpay instead',
              onPressed: busy ? null : () => _setCashAtYard(false),
            ),
          ] else ...[
            EvuddyButton(
              sun: true,
              label: remainingPay
                  ? 'Pay remaining ${CatalogRates.inr(_remainingCharge(b))} with Razorpay'
                  : 'Pay securely with Razorpay',
              onPressed: busy ? null : () => _pay(),
            ),
            const SizedBox(height: 8),
            EvuddyGhostButton(
              label: 'Request cash payment at the yard',
              onPressed: busy ? null : () => _setCashAtYard(true),
            ),
            const SizedBox(height: 8),
            EvuddyGhostButton(
              label: 'Pay using Kotak UPI QR',
              onPressed: busy ? null : () => showDialog<void>(
                context: context,
                builder: (dialogContext) => AlertDialog(
                  title: const Text('Kotak UPI payment'),
                  content: SingleChildScrollView(child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Pay ${CatalogRates.inr(cashDueNow)} to SHUBHRAX MOBILITY LIMITED.'),
                      const SizedBox(height: 12),
                      Image.asset('assets/holiday/kotak-upi-qr.jpg', fit: BoxFit.contain),
                      const SizedBox(height: 12),
                      const Text('Keep the bank reference. EVUDDY staff must confirm receipt before pickup eligibility updates. Refresh after confirmation.'),
                    ],
                  )),
                  actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close'))],
                ),
              ),
            ),
            if (walletCovers) ...[
              const SizedBox(height: 8),
              EvuddyGhostButton(
                label: 'Pay ${CatalogRates.inr(_payNow(b))} from wallet',
                onPressed: busy ? null : () => _pay(useWallet: true),
              ),
            ],
          ],
        ],
      ],
    );
  }
}

class _SwapBadge extends StatelessWidget {
  const _SwapBadge(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0xFFECFDF5),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: GoogleFonts.plusJakartaSans(
        color: const Color(0xFF047857),
        fontWeight: FontWeight.w800,
        fontSize: 10,
      ),
    ),
  );
}

class ScooterPickCard extends StatelessWidget {
  const ScooterPickCard({
    super.key,
    required this.vehicle,
    required this.selected,
    required this.fareLabel,
    required this.onTap,
  });

  final EvuddyVehicle vehicle;
  final bool selected;
  final String fareLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final batteryPercentage = vehicle.batteryPercentage;
    final pct = batteryPercentage == null
        ? null
        : batteryPercentage.clamp(0, 100) / 100;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFFFF4C2) : Colors.white,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: selected ? Evuddy.ink : Evuddy.line,
              width: selected ? 2 : 1,
            ),
            boxShadow: Evuddy.lift,
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: ScooterAvatar(
                    seed: vehicle.vehicleId.isNotEmpty
                        ? vehicle.vehicleId
                        : vehicle.registrationNumber,
                    size: 86,
                    selected: selected,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              vehicle.displayId,
                              style: GoogleFonts.plusJakartaSans(
                                fontWeight: FontWeight.w800,
                                fontSize: 18,
                              ),
                            ),
                          ),
                          Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_off_rounded,
                            color: Evuddy.ink,
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          vehicle.vehicleModel,
                          if (vehicle.registrationNumber.isNotEmpty)
                            vehicle.registrationNumber,
                          if (vehicle.currentHub.isNotEmpty)
                            'Hub ${vehicle.currentHub}',
                        ].join(' · '),
                        style: GoogleFonts.plusJakartaSans(
                          color: Evuddy.muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (pct != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(99),
                          child: LinearProgressIndicator(
                            value: pct,
                            minHeight: 6,
                            backgroundColor: Evuddy.line,
                            color: pct > 0.4 ? Evuddy.ink : Evuddy.magenta,
                          ),
                        ),
                      if (pct != null) const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          Text(
                            batteryPercentage == null
                                ? 'Battery reading unavailable'
                                : 'Battery ${batteryPercentage.round()}%',
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w800,
                              color: Evuddy.greenDeep,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            fareLabel,
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: Evuddy.greenDeep,
                            ),
                          ),
                        ],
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

class _ThankYouCard extends StatelessWidget {
  const _ThankYouCard({required this.booking, required this.depositLabel});
  final RiderBooking booking;
  final String depositLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF052E16), Color(0xFF14532D), Color(0xFF16A34A)],
        ),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: Color(0xFFFFCC00),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Color(0xFF14532D),
              size: 36,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Thank you for riding with Evuddy',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 22,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            booking.isRentToOwn
                ? '${booking.bookingId} is complete. Keep the scooter — Rent to Own has no return OTP.'
                : 'The yard has taken the scooter back. Your trip is closed on our books. Security deposit: $depositLabel — ops refunds it on the original Razorpay payment when due.',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              color: Colors.white70,
              height: 1.45,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.plusJakartaSans(
                color: Evuddy.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: GoogleFonts.plusJakartaSans(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

class _RideReviewPanel extends StatelessWidget {
  const _RideReviewPanel({
    required this.saved,
    required this.busy,
    required this.reviewStars,
    required this.vehicleStars,
    required this.hubStars,
    required this.wouldRecommend,
    required this.comment,
    required this.status,
    required this.onOverall,
    required this.onVehicle,
    required this.onHub,
    required this.onRecommend,
    required this.onSubmit,
  });

  final RideReview? saved;
  final bool busy;
  final int reviewStars;
  final int vehicleStars;
  final int hubStars;
  final bool wouldRecommend;
  final TextEditingController comment;
  final String? status;
  final ValueChanged<int> onOverall;
  final ValueChanged<int> onVehicle;
  final ValueChanged<int> onHub;
  final ValueChanged<bool> onRecommend;
  final VoidCallback onSubmit;

  Widget _stars(String label, int value, ValueChanged<int> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: GoogleFonts.plusJakartaSans(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
            color: Evuddy.muted,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: () => onChanged(i),
                icon: Icon(
                  i <= value ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: const Color(0xFFF59E0B),
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (saved != null && saved!.saved) {
      final hit = saved!;
      return SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'YOUR Evuddy RATING',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 8),
            Text(
              '★' * hit.stars,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 28,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              hit.status == 'Published'
                  ? 'Published on evuddy.com'
                  : hit.status == 'Pending'
                  ? 'With the yard team for a quick look'
                  : (hit.status.isEmpty ? 'Saved' : hit.status),
              style: GoogleFonts.plusJakartaSans(
                color: Evuddy.muted,
                fontSize: 13,
              ),
            ),
            if (hit.comment.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                hit.comment,
                style: GoogleFonts.plusJakartaSans(height: 1.45),
              ),
            ],
            if (hit.staffReply.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF4FFF8),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  'Evuddy · ${hit.staffReply}',
                  style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    }
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'HOW WAS THIS RIDE?',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 6),
          Text(
            'Rate the scooter and the yard. 4–5 star notes can appear on evuddy.com.',
            style: GoogleFonts.plusJakartaSans(
              color: Evuddy.muted,
              height: 1.4,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 12),
          _stars('Overall', reviewStars, onOverall),
          const SizedBox(height: 8),
          _stars('Scooter', vehicleStars, onVehicle),
          const SizedBox(height: 8),
          _stars('Hub / yard', hubStars, onHub),
          const SizedBox(height: 10),
          TextField(
            controller: comment,
            maxLines: 3,
            maxLength: 500,
            decoration: InputDecoration(
              hintText: 'Optional: pickup, range, and how the yard treated you',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: wouldRecommend,
            onChanged: onRecommend,
            title: Text(
              'I would recommend Evuddy',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
          EvuddyButton(
            sun: true,
            label: busy ? 'Saving…' : 'Submit rating',
            onPressed: busy ? null : onSubmit,
          ),
          if (status != null) ...[
            const SizedBox(height: 8),
            Text(status!, style: GoogleFonts.plusJakartaSans(fontSize: 13)),
          ],
        ],
      ),
    );
  }
}
