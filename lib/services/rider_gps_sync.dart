import 'dart:async';

import '../api/evuddy_api.dart';
import '../state/registration_draft.dart';
import 'rider_safety_tracker.dart';

/// Keeps phone GPS uplink on only while the server says the ride is in progress.
class RiderGpsSync {
  RiderGpsSync._();

  static void schedule(RiderBooking? booking) {
    unawaited(apply(booking));
  }

  static Future<void> apply(RiderBooking? booking) async {
    if (!registrationDraft.phoneVerified) {
      await RiderSafetyTracker.instance.stop();
      return;
    }
    if (booking == null ||
        booking.bookingId.isEmpty ||
        booking.completed ||
        booking.cancelled) {
      await RiderSafetyTracker.instance.stop();
      return;
    }

    if (!booking.inRide) {
      await RiderSafetyTracker.instance.stop();
      return;
    }

    final token = await registrationDraft.freshToken(force: false);
    if (token == null || token.isEmpty) return;

    await RiderSafetyTracker.instance.start(
      bookingId: booking.bookingId,
      idToken: token,
    );
  }
}
