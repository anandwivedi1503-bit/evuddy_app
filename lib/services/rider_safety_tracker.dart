import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../api/evuddy_api.dart';
import '../api/firebase_phone.dart';
import '../state/registration_draft.dart';
import 'security_alert_hub.dart';

/// Phone GPS uplink while a ride is active (IoT backup until fleet GPS is live).
class RiderSafetyTracker {
  RiderSafetyTracker._();
  static final RiderSafetyTracker instance = RiderSafetyTracker._();

  StreamSubscription<Position>? _sub;
  String? _bookingId;
  String? _idToken;
  DateTime? _lastUpload;
  DateTime? _lastSuccessfulUpload;
  DateTime? _lastUploadIssueNotification;
  String? _lastUploadError;
  bool _uploadInFlight = false;

  bool get active => _sub != null;
  DateTime? get lastSuccessfulUpload => _lastSuccessfulUpload;
  String? get lastUploadError => _lastUploadError;

  Future<bool> ensurePermission() async {
    if (kIsWeb) return false;
    var service = await Geolocator.isLocationServiceEnabled();
    if (!service) {
      await Geolocator.openLocationSettings();
      service = await Geolocator.isLocationServiceEnabled();
      if (!service) return false;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.deniedForever) {
      await Geolocator.openAppSettings();
      return false;
    }
    if (perm == LocationPermission.denied) return false;
    return true;
  }

  Future<bool> start({
    required String bookingId,
    required String idToken,
  }) async {
    if (bookingId.isEmpty || idToken.isEmpty) return false;
    if (_sub != null && _bookingId == bookingId) {
      _idToken = idToken;
      return true;
    }
    await stop();
    final ok = await ensurePermission();
    if (!ok) return false;
    _bookingId = bookingId;
    _idToken = idToken;
    _lastUploadError = null;
    await SecurityAlertHub.instance.push(
      title: 'Safety GPS is on',
      body: 'Your live phone location is shared with Evuddy ops during this ride. Fleet IoT will join when installed.',
      category: 'safety',
      security: true,
    );
    final LocationSettings settings =
        defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            // Keep a heartbeat while the rider is stationary as well as while
            // moving, so the operations map does not go stale at the yard.
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 15),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Evuddy ride location is active',
              notificationText: 'Your phone location is shared with Evuddy operations during this ride. Sharing stops when the ride ends or device location is turned off.',
              enableWakeLock: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
          );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      _onPosition,
      onError: (Object error) {
        _lastUploadError = 'Phone GPS is unavailable. Check device location.';
        _notifyLocationIssue(
          title: 'Ride GPS paused',
          body: 'Phone GPS is unavailable. Turn on device location to resume sharing; scooter IoT tracking is separate.',
        );
      },
    );
    return _sub != null;
  }

  Future<void> _onPosition(Position pos) async {
    final token = _idToken;
    final bookingId = _bookingId;
    if (token == null || bookingId == null || _uploadInFlight) return;
    final now = DateTime.now();
    if (_lastUpload != null &&
        now.difference(_lastUpload!) < const Duration(seconds: 15)) {
      return;
    }
    _lastUpload = now;
    _uploadInFlight = true;
    try {
      // Long rentals outlast a Firebase ID token. Refresh through the same
      // session helper used by payments, including WebView OTP sessions.
      final freshToken = EvuddyFirebase.jwtExpired(token)
          ? await registrationDraft.freshToken(force: true)
          : token;
      if (freshToken == null || freshToken.isEmpty) {
        throw StateError('Sign in again to resume ride location sharing.');
      }
      if (_bookingId != bookingId) return;
      _idToken = freshToken;
      await EvuddyApi.postRiderSafetyLocation(
        idToken: freshToken,
        bookingId: bookingId,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
      );
      _lastSuccessfulUpload = now;
      _lastUploadError = null;
    } catch (error) {
      _lastUploadError = error.toString();
      _notifyLocationIssue(
        title: 'Ride GPS upload paused',
        body: 'EVUDDY could not confirm a phone GPS update. Check your connection and keep Location enabled; operations may show the last known point.',
      );
    } finally {
      _uploadInFlight = false;
    }
  }

  void _notifyLocationIssue({required String title, required String body}) {
    final now = DateTime.now();
    final lastNotification = _lastUploadIssueNotification;
    if (lastNotification != null &&
        now.difference(lastNotification) < const Duration(minutes: 5)) {
      return;
    }
    _lastUploadIssueNotification = now;
    unawaited(
      SecurityAlertHub.instance.push(
        title: title,
        body: body,
        category: 'safety',
        security: true,
      ),
    );
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _bookingId = null;
    _idToken = null;
    _lastUpload = null;
  }
}
