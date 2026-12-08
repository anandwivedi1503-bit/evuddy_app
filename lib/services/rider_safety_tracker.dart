import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../api/evuddy_api.dart';
import 'security_alert_hub.dart';

/// Phone GPS uplink while a ride is active (IoT backup until fleet GPS is live).
class RiderSafetyTracker {
  RiderSafetyTracker._();
  static final RiderSafetyTracker instance = RiderSafetyTracker._();

  StreamSubscription<Position>? _sub;
  String? _bookingId;
  String? _idToken;
  DateTime? _lastUpload;

  bool get active => _sub != null;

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
    if (_sub != null && _bookingId == bookingId && _idToken == idToken) {
      return true;
    }
    await stop();
    final ok = await ensurePermission();
    if (!ok) return false;
    _bookingId = bookingId;
    _idToken = idToken;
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
            distanceFilter: 20,
            intervalDuration: const Duration(seconds: 15),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Evuddy ride location is active',
              notificationText: 'Your phone location is shared with Evuddy operations during this ride. Sharing stops when the ride ends or device location is turned off.',
              enableWakeLock: true,
            ),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 20,
          );
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      _onPosition,
      onError: (Object error) {
        unawaited(
          SecurityAlertHub.instance.push(
            title: 'Ride GPS paused',
            body: 'Phone GPS is unavailable. Turn on device location to resume sharing; scooter IoT tracking is separate.',
            category: 'safety',
            security: true,
          ),
        );
      },
    );
    return _sub != null;
  }

  Future<void> _onPosition(Position pos) async {
    final token = _idToken;
    final bookingId = _bookingId;
    if (token == null || bookingId == null) return;
    final now = DateTime.now();
    if (_lastUpload != null &&
        now.difference(_lastUpload!) < const Duration(seconds: 15)) {
      return;
    }
    _lastUpload = now;
    try {
      await EvuddyApi.postRiderSafetyLocation(
        idToken: token,
        bookingId: bookingId,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
      );
    } catch (_) {}
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _bookingId = null;
    _idToken = null;
    _lastUpload = null;
  }
}
