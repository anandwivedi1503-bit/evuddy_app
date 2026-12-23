import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/booking_end_schedule.dart';

/// Live seasonal skin from GET /api/festive-today. Absent on ordinary days.
class BrandCampaign {
  const BrandCampaign({
    required this.id,
    required this.theme,
    required this.ribbon,
    required this.welcomeTitle,
    required this.welcomeBody,
    required this.logoAccent,
    required this.heroImage,
    required this.date,
    required this.sessionKey,
  });

  final String id;
  final String theme;
  final String ribbon;
  final String welcomeTitle;
  final String welcomeBody;
  final String logoAccent;
  final String heroImage;
  final String date;
  final String sessionKey;

  String get revision =>
      '$id|$date|$sessionKey|$theme|$ribbon|$welcomeTitle|$welcomeBody|$logoAccent|$heroImage';

  static BrandCampaign fromJson(Map raw) {
    return BrandCampaign(
      id: raw['id']?.toString() ?? '',
      theme: raw['theme']?.toString() ?? '',
      ribbon: raw['ribbon']?.toString() ?? '',
      welcomeTitle: raw['welcomeTitle']?.toString() ?? '',
      welcomeBody: raw['welcomeBody']?.toString() ?? '',
      logoAccent: raw['logoAccent']?.toString() ?? '#18B368',
      heroImage: raw['heroImage']?.toString() ?? '',
      date: raw['date']?.toString() ?? '',
      sessionKey: raw['sessionKey']?.toString() ?? '',
    );
  }

  Color get accent {
    final hex = logoAccent.replaceAll('#', '');
    if (hex.length != 6) return const Color(0xFF18B368);
    return Color(int.parse('FF$hex', radix: 16));
  }
}

/// Talks only to the live Evuddy site. Keys stay on evuddy.com — never in the app.
class EvuddyApi {
  static const origin = 'https://www.evuddy.com';

  /// Keep-alive client so thousands of riders reuse TLS to evuddy.com.
  static final http.Client _http = http.Client();

  /// Public Razorpay key from create-order — same `keyId` Book EV keeps in the page.
  static const _keyPref = 'evuddy_rzp_key_v1';
  static String? _rzpKey;
  static bool _catalogCacheLoaded = false;
  static DateTime? _catalogFetchedAt;
  static DateTime? _catalogAttemptAt;

  /// Load the public booking catalogue at runtime so price/plan changes from
  /// the shared server can reach installed apps without a store rebuild.
  static Future<bool> refreshRentalCatalog({bool force = false}) async {
    if (!_catalogCacheLoaded) {
      _catalogCacheLoaded = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        final cached = prefs.getString('evuddy_rental_catalog_v1');
        if (cached != null && cached.isNotEmpty) {
          final decoded = jsonDecode(cached);
          if (decoded is Map) {
            CatalogRates.applyRemote(Map<String, dynamic>.from(decoded));
          }
        }
      } catch (_) {}
    }

    final lastFetch = _catalogFetchedAt;
    if (!force &&
        lastFetch != null &&
        DateTime.now().difference(lastFetch) < const Duration(minutes: 10)) {
      return false;
    }
    final lastAttempt = _catalogAttemptAt;
    if (!force &&
        lastAttempt != null &&
        DateTime.now().difference(lastAttempt) < const Duration(seconds: 30)) {
      return false;
    }
    _catalogAttemptAt = DateTime.now();
    try {
      final response = await _get(
        _u('/api/home-catalog'),
        timeout: const Duration(seconds: 8),
      );
      final json = _json(response);
      final data = json['data'];
      if (response.statusCode != 200 ||
          json['success'] != true ||
          data is! Map) {
        return false;
      }
      final catalog = Map<String, dynamic>.from(data);
      if (!CatalogRates.applyRemote(catalog)) return false;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('evuddy_rental_catalog_v1', jsonEncode(catalog));
      } catch (_) {}
      _catalogFetchedAt = DateTime.now();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _rememberRzpKey(String key) async {
    if (!key.startsWith('rzp_')) return;
    _rzpKey = key;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_keyPref, key);
    } catch (_) {}
  }

  static Future<String> cachedRazorpayKey() async {
    if (_rzpKey != null && _rzpKey!.startsWith('rzp_')) return _rzpKey!;
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_keyPref) ?? '';
      if (saved.startsWith('rzp_')) _rzpKey = saved;
      return saved.startsWith('rzp_') ? saved : '';
    } catch (_) {
      return '';
    }
  }

  static Uri _u(String path, [Map<String, String>? query]) {
    return Uri.parse('$origin$path').replace(queryParameters: query);
  }

  static Future<http.Response> _get(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    Object? last;
    for (var i = 0; i < 3; i++) {
      try {
        return await _http.get(uri, headers: headers).timeout(timeout);
      } catch (e) {
        last = e;
        await Future<void>.delayed(Duration(milliseconds: 280 * (i + 1)));
      }
    }
    throw ApiException(last?.toString() ?? 'Could not reach evuddy.com.');
  }

  static Future<http.Response> _post(
    Uri uri, {
    required Map<String, String> headers,
    required Object body,
    Duration timeout = const Duration(seconds: 20),
    int attempts = 2,
  }) async {
    Object? last;
    for (var i = 0; i < attempts; i++) {
      try {
        final r = await _http
            .post(uri, headers: headers, body: body)
            .timeout(timeout);
        if (r.statusCode == 429 && i + 1 < attempts) {
          await Future<void>.delayed(const Duration(milliseconds: 900));
          continue;
        }
        return r;
      } catch (e) {
        last = e;
        if (i + 1 < attempts) {
          await Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)));
        }
      }
    }
    throw ApiException(last?.toString() ?? 'Could not reach evuddy.com.');
  }

  static Map<String, dynamic> _json(http.Response r) {
    try {
      final body = jsonDecode(r.body);
      if (body is Map<String, dynamic>) return body;
      return {'success': false, 'message': r.body};
    } catch (_) {
      return {
        'success': false,
        'message': 'Unexpected response (${r.statusCode}).',
      };
    }
  }

  /// Same calendar the website uses. Null when the day is a normal brand day.
  static Future<BrandCampaign?> festiveToday() async {
    try {
      final r = await _get(
        _u('/api/festive-today'),
        timeout: const Duration(seconds: 8),
      );
      final j = _json(r);
      if (r.statusCode != 200 ||
          j['mode'] == 'normal' ||
          j['campaign'] is! Map) {
        return null;
      }
      return BrandCampaign.fromJson(j['campaign'] as Map);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> health() async {
    try {
      final r = await _get(
        _u('/api/health'),
        timeout: const Duration(seconds: 8),
      );
      final j = _json(r);
      return r.statusCode == 200 && j['success'] == true;
    } catch (_) {
      return false;
    }
  }

  static List<String> riderPhoneKeys(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    final ten = digits.length >= 10
        ? digits.substring(digits.length - 10)
        : digits;
    if (ten.isEmpty) return const [];
    return [ten, '+91$ten', '91$ten'];
  }

  static RiderLookup? _parseRiderLookup(http.Response r) {
    final j = _json(r);
    if (r.statusCode == 401) {
      throw ApiException(
        _message(j, 'Sign in again with your registered mobile.'),
      );
    }
    if (j['success'] == true && j['data'] is Map) {
      return RiderLookup.fromData(
        j['data'] as Map,
        message: j['message']?.toString(),
      );
    }
    if (j['success'] == true && j['data'] is List) {
      final rows = (j['data'] as List).whereType<Map>();
      if (rows.isNotEmpty) {
        return RiderLookup.fromData(
          rows.first,
          message: j['message']?.toString(),
        );
      }
    }
    if (j['success'] == true &&
        (j['riderId'] != null || j['approvalStatus'] != null)) {
      return RiderLookup.fromData(j, message: j['message']?.toString());
    }
    if (r.statusCode == 404 || j['errorCode'] == 'RIDER_NOT_FOUND') {
      return RiderLookup(
        found: false,
        message: j['message']?.toString() ?? 'Rider not found.',
      );
    }
    return null;
  }

  static Future<RiderLookup> lookupRider({
    required String phone,
    required String idToken,
  }) async {
    final headers = _auth(idToken);
    RiderLookup? missing;
    for (final key in riderPhoneKeys(phone)) {
      for (var attempt = 0; attempt < 3; attempt++) {
        final r = await _get(
          _u('/api/riders', {'phone': key, 'firebaseIdToken': idToken}),
          headers: headers,
          timeout: const Duration(seconds: 15),
        );
        final parsed = _parseRiderLookup(r);
        if (parsed != null && parsed.found) return parsed;
        if (parsed != null && !parsed.found) missing = parsed;
        if (attempt < 2) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 * (attempt + 1)),
          );
        }
      }
    }
    try {
      final mine = await myBooking(idToken);
      if (mine != null && mine.bookingId.isNotEmpty) {
        return RiderLookup(
          found: true,
          approvalStatus: 'Approved',
          bookingEnabled: true,
          message: 'Loaded from your open booking ${mine.bookingId}.',
        );
      }
    } catch (_) {}
    try {
      final history = await bookingHistory(idToken);
      if (history.isNotEmpty) {
        return const RiderLookup(
          found: true,
          approvalStatus: 'Approved',
          bookingEnabled: true,
          message: 'Loaded from your ride history on evuddy.com.',
        );
      }
    } catch (_) {}
    return missing ?? const RiderLookup.missing();
  }

  static Future<void> updateRiderProfile({
    required String idToken,
    required String riderId,
    required String fullName,
    required String email,
    String? profilePhotoUrl,
    String? instagramId,
    String? facebookId,
  }) async {
    final r = await _post(
      _u('/api/riders/me'),
      headers: _auth(idToken),
      body: jsonEncode({
        'riderId': riderId,
        'fullName': fullName.trim(),
        'email': email.trim(),
        if (profilePhotoUrl != null && profilePhotoUrl.isNotEmpty)
          'profilePhotoUrl': profilePhotoUrl,
        if (instagramId != null) 'instagramId': instagramId.trim(),
        if (facebookId != null) 'facebookId': facebookId.trim(),
        'firebaseIdToken': idToken,
      }),
      timeout: const Duration(seconds: 18),
    );
    final j = _json(r);
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Could not update profile.'));
    }
  }

  /// Mirrors the website's server-calculated first-standard-ride offer.
  /// The booking API remains authoritative when the reservation is created.
  static Future<bool?> firstRideFree({
    required String idToken,
    required String phone,
  }) async {
    final r = await _get(
      _u('/api/riders', {'phone': phone.trim()}),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true ||
        data is! Map ||
        !data.containsKey('firstRideFree')) {
      return null;
    }
    return data['firstRideFree'] == true;
  }

  static Future<String> uploadFile({
    required File file,
    required String idToken,
    String filename = 'document',
    String purpose = 'kyc-document',
  }) async {
    final bytes = await file.readAsBytes();
    final kind = sniffImageBytes(bytes);
    final req = http.MultipartRequest('POST', _u('/api/upload'))
      ..headers['Authorization'] = 'Bearer $idToken'
      ..fields['firebaseIdToken'] = idToken
      ..fields['purpose'] = purpose
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: '$filename.${kind.extension}',
          contentType: kind.mediaType,
        ),
      );
    final streamed = await req.send().timeout(const Duration(seconds: 45));
    final r = await http.Response.fromStream(streamed);
    final j = _json(r);
    final url = purpose == 'reference-document'
        ? j['referenceDocumentPublicId']?.toString()
        : j['url']?.toString() ??
            (j['data'] is Map ? (j['data'] as Map)['url']?.toString() : null);
    if (j['success'] == true && url != null && url.isNotEmpty) return url;
    throw ApiException(
      j['error']?.toString() ??
          j['message']?.toString() ??
          'File upload failed.',
    );
  }

  static Future<List<BatteryEvidenceRecord>> batteryEvidence({
    required String idToken,
    required String bookingId,
    required String stage,
  }) async {
    final response = await _get(
      _u('/api/battery-evidence', {'bookingId': bookingId, 'stage': stage}),
      headers: {'Authorization': 'Bearer $idToken', ..._clientHeaders},
      timeout: const Duration(seconds: 20),
    );
    final json = _json(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        json['success'] != true) {
      throw ApiException(_message(json, 'Unable to load battery evidence.'));
    }
    final rows = json['data'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map(BatteryEvidenceRecord.fromJson)
        .toList(growable: false);
  }

  static Future<BatteryEvidenceRecord> submitBatteryEvidence({
    required String idToken,
    required String bookingId,
    required String stage,
    required File batteryPhoto,
    required File meterPhoto,
    required double batteryPercentage,
    required double odometerKm,
    String batteryId = '',
  }) async {
    final request = http.MultipartRequest('POST', _u('/api/battery-evidence'))
      ..headers.addAll({'Authorization': 'Bearer $idToken', ..._clientHeaders})
      ..fields.addAll({
        'bookingId': bookingId,
        'stage': stage,
        'batteryPercentage': batteryPercentage.toString(),
        'odometerKm': odometerKm.toString(),
        'batteryId': batteryId.trim(),
      })
      ..files.addAll([
        await _batteryPhotoPart('batteryPhoto', batteryPhoto),
        await _batteryPhotoPart('meterPhoto', meterPhoto),
      ]);
    final response = await _sendBatteryMultipart(request);
    final json = _json(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        json['success'] != true ||
        json['data'] is! Map) {
      throw ApiException(_message(json, 'Unable to save battery photos.'));
    }
    return BatteryEvidenceRecord.fromJson(json['data'] as Map);
  }

  static Future<BatterySwapSubmission> submitRiderBatterySwap({
    required String idToken,
    required String bookingId,
    required String swapId,
    required String batteryOutId,
    required String batteryInId,
    required double batteryOutPercentage,
    required double batteryInPercentage,
    required double odometerKm,
    required File batteryOutPhoto,
    required File batteryInPhoto,
    required File meterPhoto,
    String stationName = '',
  }) async {
    final request =
        http.MultipartRequest('POST', _u('/api/rider/battery-swaps'))
          ..headers.addAll({
            'Authorization': 'Bearer $idToken',
            ..._clientHeaders,
          })
          ..fields.addAll({
            'bookingId': bookingId,
            'swapId': swapId,
            'batteryOutId': batteryOutId.trim(),
            'batteryInId': batteryInId.trim(),
            'batteryOutPercentage': batteryOutPercentage.toString(),
            'batteryInPercentage': batteryInPercentage.toString(),
            'odometerKm': odometerKm.toString(),
            'stationName': stationName.trim(),
          })
          ..files.addAll([
            await _batteryPhotoPart('batteryOutPhoto', batteryOutPhoto),
            await _batteryPhotoPart('batteryInPhoto', batteryInPhoto),
            await _batteryPhotoPart('meterPhoto', meterPhoto),
          ]);
    final response = await _sendBatteryMultipart(request);
    final json = _json(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        json['success'] != true) {
      throw ApiException(_message(json, 'Unable to save this battery swap.'));
    }
    final usage = json['usage'];
    final used = usage is Map ? (_asDouble(usage['used']) ?? 0).round() : 0;
    return BatterySwapSubmission(
      used: used,
      message: json['message']?.toString() ?? 'Swap photos saved for review.',
    );
  }

  static Future<http.Response> _sendBatteryMultipart(
    http.MultipartRequest request,
  ) async {
    try {
      final streamed = await request.send().timeout(
        const Duration(seconds: 60),
      );
      return await http.Response.fromStream(streamed);
    } catch (error) {
      throw ApiException(
        'Upload did not finish. Check your connection and retry. $error',
      );
    }
  }

  static Future<http.MultipartFile> _batteryPhotoPart(String field, File file) {
    final extension = file.path.split('.').last.toLowerCase();
    final subtype = switch (extension) {
      'png' => 'png',
      'webp' => 'webp',
      'heic' || 'heif' => 'heic',
      _ => 'jpeg',
    };
    return http.MultipartFile.fromPath(
      field,
      file.path,
      contentType: MediaType('image', subtype),
    );
  }

  static Future<RegisterResult> createRider(Map<String, dynamic> body) async {
    final token = body['firebaseIdToken']?.toString();
    final r = await _post(
      _u('/api/riders'),
      headers: {
        ..._publicHeaders,
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    );
    final j = _json(r);
    final errors = <String>[];
    final raw = j['errors'];
    if (raw is List) {
      errors.addAll(raw.map((e) => e.toString()));
    }
    return RegisterResult(
      ok: r.statusCode >= 200 && r.statusCode < 300 && j['success'] == true,
      statusCode: r.statusCode,
      message:
          j['message']?.toString() ??
          (errors.isEmpty ? null : errors.join(' ')),
      errors: errors,
      riderExists: j['riderExists'] == true,
      riderId:
          (j['riderId'] ??
                  (j['data'] is Map ? (j['data'] as Map)['riderId'] : null))
              ?.toString(),
      riderStatus:
          j['riderStatus']?.toString() ??
          (j['data'] is Map
              ? (j['data'] as Map)['approvalStatus']?.toString()
              : null) ??
          j['approvalStatus']?.toString(),
      bookingEnabled:
          j['bookingEnabled'] == true ||
          (j['data'] is Map && (j['data'] as Map)['bookingEnabled'] == true) ||
          RiderLookup.isApprovedStatus(
            j['riderStatus']?.toString() ??
                (j['data'] is Map
                    ? (j['data'] as Map)['approvalStatus']?.toString()
                    : null) ??
                j['approvalStatus']?.toString() ??
                '',
          ),
    );
  }

  static Future<List<EvuddyCity>> cities() async {
    final r = await _get(_u('/api/cities'));
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) return [];
    return data
        .whereType<Map>()
        .map(
          (e) => EvuddyCity(
            id: e['_id']?.toString() ?? '',
            name: e['cityName']?.toString() ?? '',
            state: e['state']?.toString() ?? '',
          ),
        )
        .where((c) => c.name.isNotEmpty)
        .toList();
  }

  static Future<List<EvuddyHub>> hubs({String? city}) async {
    final r = await _get(
      _u('/api/hubs', city == null || city.isEmpty ? null : {'city': city}),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) return [];
    return data
        .whereType<Map>()
        .map(EvuddyHub.fromJson)
        .where((h) => h.name.isNotEmpty)
        .toList();
  }

  static Future<List<EvuddyVehicle>> vehicles({
    String? city,
    String? hub,
  }) async {
    final page = await vehiclesPage(city: city, hub: hub);
    return page.items;
  }

  static Future<ApiListPage<EvuddyVehicle>> vehiclesPage({
    String? city,
    String? hub,
    String? cursor,
    int limit = 200,
  }) async {
    final query = <String, String>{
      'limit': '$limit',
      if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
      if (hub != null && hub.trim().isNotEmpty) 'hub': hub.trim().toUpperCase(),
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    };
    final r = await _get(_u('/api/vehicles', query));
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) {
      throw ApiException(_message(j, 'Unable to load available scooters.'));
    }
    final pagination = j['pagination'];
    return ApiListPage<EvuddyVehicle>(
      items: data
          .whereType<Map>()
          .map(EvuddyVehicle.fromJson)
          .where((v) => v.isBookable)
          .toList(),
      hasMore: pagination is Map && pagination['hasMore'] == true,
      nextCursor: pagination is Map
          ? pagination['nextCursor']?.toString() ?? ''
          : '',
    );
  }

  static const _clientHeaders = {
    'x-evuddy-client': 'app',
    'x-evuddy-client-capabilities': 'pickupCityAck,firstPaymentHalfRental,batteryEvidence,rentalPostpaid',
  };

  static Map<String, String> _auth(String idToken) => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer $idToken',
    ..._clientHeaders,
  };

  static Map<String, String> get _publicHeaders => {
    'Content-Type': 'application/json',
    ..._clientHeaders,
  };

  static Future<MineBookings> fetchMine(String idToken) async {
    final r = await _get(
      _u('/api/bookings/mine'),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    if (r.statusCode == 401 || j['success'] != true) {
      throw ApiException(_message(j, 'Unable to load your booking.'));
    }
    final data = j['data'];
    final last = j['lastCompleted'];
    return MineBookings(
      active: data is Map ? RiderBooking.fromJson(data) : null,
      lastCompleted: last is Map ? RiderBooking.fromJson(last) : null,
    );
  }

  static Future<RiderBooking?> myBooking(String idToken) async {
    final mine = await fetchMine(idToken);
    return mine.active ?? (mine.lastCompleted?.isPeriodicRental == true &&
        (mine.lastCompleted?.pendingAmount ?? 0) > 0.009 ? mine.lastCompleted : null);
  }

  static Future<void> confirmRentalPeriod(String idToken) async {
    final response = await _post(_u('/api/rider/rental-continue'),
      headers: _auth(idToken), body: jsonEncode({}), timeout: const Duration(seconds: 20));
    final data = _json(response);
    if (response.statusCode < 200 || response.statusCode >= 300 || data['success'] != true) {
      throw ApiException(_message(data, 'Unable to confirm the next rental period.'));
    }
  }

  /// Saves the rider's payment preference for the open booking. Selecting cash
  /// only queues the request for yard collection; staff confirmation records
  /// the actual payment and is still required before pickup can proceed.
  static Future<Map<String, dynamic>> requestCashAtYard({
    required String idToken,
    required String bookingId,
    required bool cashAtYard,
  }) async {
    final response = await _post(
      _u('/api/payments/cash/request'),
      headers: _auth(idToken),
      body: jsonEncode({
        'bookingId': bookingId,
        'preference': cashAtYard ? 'CASH_AT_YARD' : 'RAZORPAY',
      }),
      timeout: const Duration(seconds: 18),
    );
    final json = _json(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        json['success'] != true) {
      throw ApiException(_message(json, 'Unable to update your payment choice.'));
    }
    return json;
  }

  static Future<List<RideReview>> myReviews(
    String idToken, {
    String? bookingId,
  }) async {
    final uri = _u('/api/reviews/mine').replace(
      queryParameters: bookingId == null || bookingId.trim().isEmpty
          ? null
          : {'bookingId': bookingId.trim()},
    );
    final r = await _get(
      uri,
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) return [];
    return data.whereType<Map>().map(RideReview.fromJson).toList();
  }

  static Future<Map<String, dynamic>> myReferrals(String idToken) async {
    final response = await _get(
      _u('/api/referrals'),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 18),
    );
    final json = _json(response);
    final data = json['data'];
    if (response.statusCode != 200 || json['success'] != true || data is! Map) {
      throw ApiException(_message(json, 'Could not load referral rewards.'));
    }
    return Map<String, dynamic>.from(data);
  }

  /// Same as evuddy.com Book EV before reserve — frees an abandoned unpaid hold.
  static Future<void> releaseUnpaidReserveIfAny(String idToken) async {
    try {
      await _post(
        _u('/api/bookings/release-unpaid-reserve'),
        headers: _auth(idToken),
        body: jsonEncode({}),
        attempts: 1,
        timeout: const Duration(seconds: 12),
      );
    } catch (_) {}
  }

  static Future<RiderBooking> createBooking({
    required String idToken,
    required String userName,
    required String userPhone,
    required String riderId,
    required String vehicleId,
    required EvuddyHub hub,
    required String city,
    required String rentalMode,
    String? rentalPlanId,
    String rentalPaymentMode = 'UPFRONT',
    double? securityDeposit,
    String? duration,
    int rentalUnits = 1,
    String? referenceBy,
    String? bookingRequestId,
    RtoAgreement? rto,
  }) async {
    final requestId = (bookingRequestId != null && bookingRequestId.isNotEmpty)
        ? bookingRequestId
        : '${DateTime.now().microsecondsSinceEpoch}-$userPhone';
    final body = {
      'bookingRequestId': requestId,
      'userName': userName,
      'userPhone': userPhone,
      'riderId': riderId,
      'vehicleId': vehicleId,
      'startHub': hub.code.isNotEmpty ? hub.code : hub.name,
      'pickupHubName': hub.name.isNotEmpty ? hub.name : hub.location,
      'hubAliases': [
        hub.name,
        hub.code,
        hub.location,
        city,
      ].where((s) => s.isNotEmpty).toList(),
      'city': city,
      'pickupCity': city,
      'rentalMode': rentalMode,
      'rentalPaymentMode': rentalPaymentMode,
      if (rentalPlanId != null && rentalPlanId.isNotEmpty)
        'rentalPlanId': rentalPlanId,
      if (securityDeposit != null && securityDeposit > 0)
        'securityDeposit': securityDeposit,
      if (duration != null && duration.isNotEmpty) 'rentalDuration': duration,
      if (rentalUnits > 1) 'rentalUnits': rentalUnits,
      if (duration == 'Hourly' && rentalUnits > 0) 'rentalHours': rentalUnits,
      if (referenceBy != null && referenceBy.isNotEmpty)
        'referenceBy': referenceBy,
      'firebaseIdToken': idToken,
      'paymentMode': 'Razorpay',
      'paymentStatus': 'Pending',
      if (rto != null) ...rto.toJson(),
    };
    await releaseUnpaidReserveIfAny(idToken);
    final r = await _post(
      _u('/api/bookings'),
      headers: _auth(idToken),
      body: jsonEncode(body),
    );
    final j = _json(r);
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Booking failed.'));
    }
    final data = j['data'];
    if (data is Map) return RiderBooking.fromJson(data);
    final id = j['bookingId']?.toString();
    if (id == null || id.isEmpty) {
      throw ApiException('Booking was created but no booking ID was returned.');
    }
    return RiderBooking(bookingId: id);
  }

  static Future<PaymentStart> startPayment({
    required String idToken,
    required String bookingMongoId,
    required double amountRupees,
    bool useWallet = false,
  }) async {
    // Same body + 25s abort as live Book EV `payWithRazorpay` on evuddy.com.
    // Remaining fare must mint a new order (kebuone-website create-order) —
    // do not retry this POST or two Razorpay orders can be created.
    http.Response r;
    try {
      r = await _post(
        _u('/api/razorpay/create-order'),
        headers: _auth(idToken),
        body: jsonEncode({
          'bookingMongoId': bookingMongoId,
          'amount': amountRupees,
          'firebaseIdToken': idToken,
          if (useWallet) 'useWallet': true,
          if (useWallet) 'paymentMethod': 'wallet',
        }),
        timeout: const Duration(seconds: 25),
        attempts: 1,
      );
    } catch (_) {
      throw ApiException('Could not open Razorpay. Please try again.');
    }
    final j = _json(r);
    var parsed = parseCreateOrder(j, amountRupees: amountRupees);
    var key = parsed.order?.keyId ?? '';
    if (key.startsWith('rzp_')) await _rememberRzpKey(key);
    if (!parsed.needsCheckout &&
        parsed.order != null &&
        parsed.order!.orderId.startsWith('order_')) {
      key = await cachedRazorpayKey();
      if (key.startsWith('rzp_')) {
        parsed = PaymentStart.checkout(
          RazorpayOrder(
            keyId: key,
            orderId: parsed.order!.orderId,
            amount: parsed.order!.amount,
            currency: parsed.order!.currency,
            name: parsed.order!.name,
            image: parsed.order!.image,
          ),
        );
      }
    }
    if (parsed.order != null &&
        parsed.order!.orderId.startsWith('order_') &&
        !parsed.needsCheckout) {
      throw ApiException(
        'evuddy.com did not return a Razorpay key or order id.',
      );
    }
    return parsed;
  }

  /// Open Checkout only when create-order returned `orderId` + `keyId`.
  /// A captured payment must not reuse that order — remaining rupees come
  /// back as a new `order_`.
  static PaymentStart parseCreateOrder(
    Map j, {
    double amountRupees = 0,
    String fallbackKey = '',
  }) {
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Unable to create Razorpay order.'));
    }
    if (j['paidWithWallet'] == true) {
      return PaymentStart.settled(
        booking: RiderBooking.fromJson(j),
        wallet: true,
      );
    }
    final booking = RiderBooking.fromJson(j);
    final order = RazorpayOrder.fromJson(j);
    final key = order.keyId.startsWith('rzp_')
        ? order.keyId
        : (fallbackKey.startsWith('rzp_') ? fallbackKey : '');
    if (order.orderId.startsWith('order_') && key.startsWith('rzp_')) {
      return PaymentStart.checkout(
        RazorpayOrder(
          keyId: key,
          orderId: order.orderId,
          amount: order.amount > 0
              ? order.amount
              : (amountRupees * 100).roundToDouble(),
          currency: order.currency.isEmpty ? 'INR' : order.currency,
          name: order.name,
          image: order.image,
        ),
      );
    }
    if (order.orderId.startsWith('order_')) {
      return PaymentStart.checkout(
        RazorpayOrder(
          keyId: key,
          orderId: order.orderId,
          amount: order.amount > 0
              ? order.amount
              : (amountRupees * 100).roundToDouble(),
          currency: order.currency.isEmpty ? 'INR' : order.currency,
          name: order.name,
          image: order.image,
        ),
      );
    }
    if (j['alreadyCaptured'] == true || booking.due <= 0.009) {
      return PaymentStart.settled(booking: booking);
    }
    throw ApiException(_message(j, 'Unable to create Razorpay order.'));
  }

  static Future<RazorpayOrder> createRazorpayOrder({
    required String idToken,
    required String bookingMongoId,
    required double amountRupees,
  }) async {
    final started = await startPayment(
      idToken: idToken,
      bookingMongoId: bookingMongoId,
      amountRupees: amountRupees,
    );
    if (started.order == null || !started.order!.orderId.startsWith('order_')) {
      throw ApiException('This amount is already settled on the booking.');
    }
    return started.order!;
  }

  static Future<List<RideHistoryItem>> bookingHistory(String idToken) async {
    final page = await bookingHistoryPage(idToken);
    return page.items;
  }

  static Future<ApiListPage<RideHistoryItem>> bookingHistoryPage(
    String idToken, {
    String? cursor,
    int limit = 40,
  }) async {
    final r = await _get(
      _u('/api/bookings/history', {
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      }),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) {
      throw ApiException(_message(j, 'Unable to load ride history.'));
    }
    final pagination = j['pagination'];
    return ApiListPage<RideHistoryItem>(
      items: data.whereType<Map>().map(RideHistoryItem.fromJson).toList(),
      hasMore: pagination is Map && pagination['hasMore'] == true,
      nextCursor: pagination is Map
          ? pagination['nextCursor']?.toString() ?? ''
          : '',
    );
  }

  static Future<List<PaymentReceipt>> myReceipts(String idToken) async {
    final page = await myReceiptsPage(idToken);
    return page.items;
  }

  static Future<ApiListPage<PaymentReceipt>> myReceiptsPage(
    String idToken, {
    String? cursor,
    int limit = 40,
  }) async {
    final r = await _get(
      _u('/api/receipts/mine', {
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      }),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) {
      throw ApiException(_message(j, 'Unable to load payment receipts.'));
    }
    final pagination = j['pagination'];
    return ApiListPage<PaymentReceipt>(
      items: data.whereType<Map>().map(PaymentReceipt.fromJson).toList(),
      hasMore: pagination is Map && pagination['hasMore'] == true,
      nextCursor: pagination is Map
          ? pagination['nextCursor']?.toString() ?? ''
          : '',
    );
  }

  static Future<RideReview> submitReview({
    required String idToken,
    required String bookingId,
    required int stars,
    int? vehicleStars,
    int? hubStars,
    String comment = '',
    bool wouldRecommend = true,
  }) async {
    final vehicle = vehicleStars ?? stars;
    final hub = hubStars ?? stars;
    final r = await _post(
      _u('/api/reviews'),
      headers: _auth(idToken),
      body: jsonEncode({
        'bookingId': bookingId,
        'stars': stars,
        'vehicleStars': vehicle,
        'hubStars': hub,
        'comment': comment,
        'reply': comment,
        'riderReply': comment,
        'reviewComment': comment,
        'wouldRecommend': wouldRecommend,
        'firebaseIdToken': idToken,
      }),
    );
    final j = _json(r);
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Could not save your review.'));
    }
    final data = j['data'];
    if (data is Map) return RideReview.fromJson(data);
    return RideReview(bookingId: bookingId, stars: stars, comment: comment);
  }

  static Future<List<SupportTicket>> myTickets(String idToken) async {
    final r = await _get(
      _u('/api/tickets/mine'),
      headers: _auth(idToken),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    final data = j['data'];
    if (j['success'] != true || data is! List) return [];
    return data.whereType<Map>().map(SupportTicket.fromJson).toList();
  }

  static Future<SupportTicket> createTicket({
    required String idToken,
    required String bookingId,
    required String userId,
    required String category,
    required String description,
  }) async {
    final r = await _post(
      _u('/api/tickets'),
      headers: _auth(idToken),
      body: jsonEncode({
        'ticketId': 'BK-${DateTime.now().millisecondsSinceEpoch}',
        'bookingId': bookingId,
        'userId': userId,
        'category': category,
        'description': description,
        'firebaseIdToken': idToken,
      }),
    );
    final j = _json(r);
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Could not send support ticket.'));
    }
    final data = j['data'];
    if (data is Map) return SupportTicket.fromJson(data);
    return SupportTicket(
      ticketId: j['ticketId']?.toString() ?? '',
      category: category,
      status: 'OPEN',
      description: description,
    );
  }

  static Future<Map<String, dynamic>> _postVerifyPayment({
    required String idToken,
    required String bookingMongoId,
    String? orderId,
    String? paymentId,
    String? signature,
    bool recover = false,
  }) async {
    final r = await _post(
      _u('/api/razorpay/verify-payment'),
      headers: _auth(idToken),
      body: jsonEncode({
        'bookingMongoId': bookingMongoId,
        'firebaseIdToken': idToken,
        if (recover) 'recover': true,
        'razorpay_order_id': ?orderId,
        'razorpay_payment_id': ?paymentId,
        'razorpay_signature': ?signature,
      }),
    );
    return _json(r);
  }

  static Future<RiderBooking> verifyPayment({
    required String idToken,
    required String bookingMongoId,
    String? orderId,
    String? paymentId,
    String? signature,
    bool recover = false,
  }) async {
    Map<String, dynamic>? j;
    if (!recover) {
      for (var i = 0; i < 3; i++) {
        j = await _postVerifyPayment(
          idToken: idToken,
          bookingMongoId: bookingMongoId,
          orderId: orderId,
          paymentId: paymentId,
          signature: signature,
        );
        if (j['success'] == true) break;
        if (i < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 1200));
        }
      }
    }
    if (j == null || j['success'] != true) {
      j = await _postVerifyPayment(
        idToken: idToken,
        bookingMongoId: bookingMongoId,
        orderId: orderId,
        paymentId: paymentId,
        signature: signature,
        recover: true,
      );
    }
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Could not verify payment.'));
    }
    return RiderBooking.fromJson(j);
  }

  static Future<void> notifyPickupOtp({
    required String idToken,
    required String bookingId,
  }) async {
    await _post(
      _u('/api/notify/booking-otp'),
      headers: _auth(idToken),
      body: jsonEncode({'bookingId': bookingId}),
      timeout: const Duration(seconds: 15),
    );
  }

  /// SMS / email one hour before rental ends (server mirrors local reminder).
  static Future<void> notifyRentalReminder({
    required String idToken,
    required String bookingId,
    required String phone,
    required String endsAtIso,
    required String duration,
    required int units,
  }) async {
    await _post(
      _u('/api/notify/rental-end-reminder'),
      headers: _auth(idToken),
      body: jsonEncode({
        'bookingId': bookingId,
        'phone': phone,
        'endsAt': endsAtIso,
        'rentalDuration': duration,
        'rentalUnits': units,
        'leadMinutes': 60,
      }),
      timeout: const Duration(seconds: 15),
      attempts: 1,
    );
  }

  static Future<ReceiptDeliveryResult> deliverPaymentReceipt({
    required String idToken,
    required String bookingId,
    required String bookingMongoId,
    required String email,
    required String phone,
    required double amountRupees,
  }) async {
    final channels = <String>{};
    final body = {
      'bookingId': bookingId,
      if (bookingMongoId.isNotEmpty) 'bookingMongoId': bookingMongoId,
      'email': email,
      'phone': phone,
      'amount': amountRupees,
      'firebaseIdToken': idToken,
    };
    for (final path in [
      '/api/receipts/deliver',
      '/api/notify/payment-receipt',
    ]) {
      try {
        final r = await _post(
          _u(path),
          headers: _auth(idToken),
          body: jsonEncode(body),
          timeout: const Duration(seconds: 18),
          attempts: 1,
        );
        final j = _json(r);
        if (j['success'] == true) {
          final list = j['channels'];
          if (list is List) {
            channels.addAll(list.map((e) => e.toString()));
          }
          if (j['emailSent'] == true) channels.add('email');
          if (j['smsSent'] == true) channels.add('SMS');
        }
      } catch (_) {}
    }
    if (channels.isEmpty && email.isNotEmpty) channels.add('email');
    if (channels.isEmpty && phone.isNotEmpty) channels.add('SMS');
    return ReceiptDeliveryResult(channels: channels.toList());
  }

  static Future<void> postRiderSafetyLocation({
    required String idToken,
    required String bookingId,
    required double latitude,
    required double longitude,
    double? accuracyMeters,
  }) async {
    final response = await _post(
      _u('/api/rider/location'),
      headers: _auth(idToken),
      body: jsonEncode({
        'bookingId': bookingId,
        'latitude': latitude,
        'longitude': longitude,
        ...?(accuracyMeters == null
            ? null
            : {'accuracyMeters': accuracyMeters}),
        'source': 'phone_gps',
        'firebaseIdToken': idToken,
      }),
      timeout: const Duration(seconds: 12),
      attempts: 1,
    );
    final json = _json(response);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        json['success'] != true) {
      throw ApiException(
        _message(json, 'EVUDDY could not save this ride location.'),
      );
    }
  }

  static Future<void> acceptRiderConsents({required String idToken}) async {
    final response = await _post(
      _u('/api/riders/me/consent'),
      headers: _auth(idToken),
      body: jsonEncode({
        'riderAgreementAccepted': true,
        'activeRideLocationConsentAccepted': true,
      }),
      timeout: const Duration(seconds: 15),
    );
    final data = _json(response);
    if (data['success'] != true) {
      throw ApiException(_message(data, 'Could not record your ride consent.'));
    }
  }

  static Future<RefundStart> requestDepositRefund({
    required String idToken,
    required String bookingId,
    String bookingMongoId = '',
    String paymentId = '',
    double amountRupees = 2500,
  }) async {
    Future<Map<String, dynamic>> post(
      String path,
      Map<String, dynamic> body,
    ) async {
      final r = await _post(
        _u(path),
        headers: _auth(idToken),
        body: jsonEncode(body),
        timeout: const Duration(seconds: 20),
        attempts: 1,
      );
      return _json(r);
    }

    final payload = {
      'bookingId': bookingId,
      if (bookingMongoId.isNotEmpty) 'bookingMongoId': bookingMongoId,
      'firebaseIdToken': idToken,
      'amount': amountRupees,
      'type': 'security_deposit',
      'reason': 'Security deposit refund after scooter return',
      if (paymentId.isNotEmpty) 'razorpay_payment_id': paymentId,
      if (paymentId.isNotEmpty) 'paymentId': paymentId,
    };
    Map<String, dynamic> j = {};
    for (final path in [
      '/api/refunds',
      '/api/bookings/refund',
      '/api/razorpay/refund',
    ]) {
      try {
        j = await post(path, payload);
      } catch (_) {
        continue;
      }
      if (j['success'] == true) break;
      final msg = _message(j, '').toLowerCase();
      if (msg.contains('unauthorized') || msg.contains('sign in')) continue;
      if (j.isNotEmpty) break;
    }
    if (j['success'] == true) {
      RazorpayOrder? order;
      try {
        order = RazorpayOrder.fromJson(j);
      } catch (_) {
        order = null;
      }
      if (order != null &&
          !(order.orderId.startsWith('order_') &&
              order.keyId.startsWith('rzp_'))) {
        order = null;
      }
      return RefundStart(
        ok: true,
        message: _message(
          j,
          'Deposit refund queued on Razorpay to the original UPI / card.',
        ),
        order: order,
        refundId:
            (j['refundId'] ?? j['id'] ?? j['razorpayRefundId'])?.toString() ??
            '',
      );
    }
    try {
      await createTicket(
        idToken: idToken,
        bookingId: bookingId,
        userId: bookingId,
        category: 'REFUND_REQUEST',
        description:
            'Please refund security deposit ${CatalogRates.inr(amountRupees)} for booking $bookingId to the original Razorpay payment.',
      );
      return const RefundStart(
        ok: true,
        message: 'Razorpay Checkout opens when finance returns an order. A deposit refund ticket was sent to the yard so the hold can be released to the original UPI / card.',
      );
    } catch (_) {}
    throw ApiException(
      _message(
        j,
        'Could not open Razorpay refund automatically. Open Command center again after the yard marks the scooter returned.',
      ),
    );
  }

  static Future<RideActionResult> rideAction({
    required String idToken,
    required bool start,
    String? bookingId,
    bool riderCustodyConfirmed = false,
  }) async {
    final r = await _post(
      _u(start ? '/api/rides/rider-start' : '/api/rides/rider-end'),
      headers: _auth(idToken),
      body: jsonEncode({
        'firebaseIdToken': idToken,
        if (bookingId != null && bookingId.isNotEmpty) 'bookingId': bookingId,
        if (start) 'riderCustodyConfirmed': riderCustodyConfirmed,
      }),
      timeout: const Duration(seconds: 15),
    );
    final j = _json(r);
    if (j['success'] != true) {
      throw ApiException(_message(j, 'Unable to update ride.'));
    }
    final booking = RiderBooking.fromJson(j);
    final topEnd =
        (j['rideEndOTP'] ?? j['rideEndOtp'])?.toString().trim() ?? '';
    return RideActionResult(
      message:
          j['message']?.toString() ??
          (start
              ? 'Ride started. Pay any remaining amount before you return.'
              : 'Ride end OTP is ready. Tell this to the yard to return the scooter.'),
      rideEndOtp: topEnd.isNotEmpty ? topEnd : booking.rideEndOtp,
      rideStatus: (j['rideStatus']?.toString() ?? '').trim().isNotEmpty
          ? j['rideStatus'].toString()
          : booking.rideStatus,
    );
  }

  static String _message(Map j, String fallback) {
    final errors = j['errors'];
    if (errors is List && errors.isNotEmpty) {
      return errors.map((e) => e.toString()).join(' ');
    }
    return j['details']?.toString() ?? j['message']?.toString() ?? fallback;
  }
}

class RentalTier {
  const RentalTier({
    required this.id,
    required this.name,
    required this.daily,
    required this.weekly,
    required this.monthly,
    required this.swapLabel,
    required this.serviceLabel,
    required this.description,
    this.includedBatterySwaps = 0,
    this.unlimitedBatterySwaps = false,
  });

  final String id;
  final String name;
  final int daily;
  final int weekly;
  final int monthly;
  final int includedBatterySwaps;
  final bool unlimitedBatterySwaps;
  final String swapLabel;
  final String serviceLabel;
  final String description;

  int rateFor(String duration) => switch (duration) {
    'Weekly' => weekly,
    'Monthly' => monthly,
    _ => daily,
  };
}

/// Rider catalogue. Tier prices and benefits mirror the booking API.
class CatalogRates {
  /// Compatibility rates used only when an older installed app sends no tier ID.
  static int _hourly = 60;
  static int _daily = 199;
  static int _weekly = 1393;
  static int _monthly = 5970;
  static int _rtoDaily = 300;
  static int _rtoMonths = 20;
  static int _securityDeposit = 2500;
  static int get hourly => _hourly;
  static int get daily => _daily;
  static int get weekly => _weekly;
  static int get monthly => _monthly;
  static int get rtoDaily => _rtoDaily;
  static int get rtoMonths => _rtoMonths;
  static int get securityDeposit => _securityDeposit;
  static int _minimumSecurityDeposit = 1500;
  static int get minimumSecurityDeposit => _minimumSecurityDeposit;
  static bool _showRentToOwnPromo = true;
  static bool get showRentToOwnPromo => _showRentToOwnPromo;
  static const standardSecurityDeposits = <double>[2500];

  static double configuredSecurityDeposit(num? value) {
    return securityDeposit.toDouble();
  }

  static List<double> securityDepositChoices(num? configured) {
    return <double>[securityDeposit.toDouble()];
  }

  static const gstNote = 'GST included on rental';
  static const partnerMonths = 48;
  static const partnerMinFleet = 5;
  static const lowSpeedPerScooter = 60000;
  static const highSpeedPerScooter = 90000;
  static const lowSpeedMonthlyForFive = 15000;
  static const highSpeedMonthlyForFive = 18000;

  static List<RentalTier> _rentalTiers = <RentalTier>[
    RentalTier(
      id: 'lite',
      name: 'EVUDDY Lite',
      daily: 199,
      weekly: 1393,
      monthly: 5970,
      includedBatterySwaps: 2,
      swapLabel: '2 battery swaps included',
      serviceLabel: 'Basic maintenance support',
      description: 'An everyday plan with two swaps included.',
    ),
    RentalTier(
      id: 'plus',
      name: 'EVUDDY Plus',
      daily: 230,
      weekly: 1610,
      monthly: 6900,
      includedBatterySwaps: 3,
      swapLabel: '3 battery swaps included',
      serviceLabel: 'Maintenance support',
      description: 'Extra swap flexibility for busy weeks.',
    ),
    RentalTier(
      id: 'pro',
      name: 'EVUDDY Pro',
      daily: 249,
      weekly: 1743,
      monthly: 7470,
      unlimitedBatterySwaps: true,
      swapLabel: 'Unlimited battery swaps',
      serviceLabel: 'Priority service',
      description: 'Unlimited swaps with priority service.',
    ),
    RentalTier(
      id: 'prime',
      name: 'EVUDDY Prime',
      daily: 130,
      weekly: 910,
      monthly: 3900,
      swapLabel: 'Pay for battery swaps as used',
      serviceLabel: 'Basic maintenance support',
      description: 'Lower rental price; swaps are billed separately.',
    ),
  ];

  static List<RentalTier> get rentalTiers => List.unmodifiable(_rentalTiers);

  static int _catalogInt(Object? value, int fallback) {
    final parsed = value is num ? value.toInt() : int.tryParse('$value');
    return parsed != null && parsed > 0 ? parsed : fallback;
  }

  /// Applies a validated public catalogue response. A partial/malformed plan
  /// list is ignored so an old app keeps its last known-good fallback.
  static bool applyRemote(Map<String, dynamic> catalog) {
    final rates = catalog['rates'];
    if (rates is! Map) return false;
    final remotePlans = catalog['rentalPlans'];
    if (remotePlans is! List) return false;

    final parsedById = <String, RentalTier>{};
    for (final item in remotePlans) {
      if (item is! Map) continue;
      final row = Map<String, dynamic>.from(item);
      final id = '${row['id'] ?? ''}'.trim().toLowerCase();
      RentalTier? base;
      for (final tier in _rentalTiers) {
        if (tier.id == id) {
          base = tier;
          break;
        }
      }
      final rawRates = row['rates'];
      if (base == null || rawRates is! Map) continue;
      final planRates = Map<String, dynamic>.from(rawRates);
      final dailyRate = _catalogInt(planRates['Daily'], base.daily);
      final weeklyRate = _catalogInt(planRates['Weekly'], base.weekly);
      final monthlyRate = _catalogInt(planRates['Monthly'], base.monthly);
      parsedById[id] = RentalTier(
        id: id,
        name: '${row['name'] ?? base.name}',
        daily: dailyRate,
        weekly: weeklyRate,
        monthly: monthlyRate,
        includedBatterySwaps: _catalogInt(
          row['includedBatterySwaps'],
          base.includedBatterySwaps,
        ),
        unlimitedBatterySwaps:
            row['unlimitedBatterySwaps'] == true || base.unlimitedBatterySwaps,
        swapLabel: '${row['batterySwapLabel'] ?? base.swapLabel}',
        serviceLabel: '${row['serviceLabel'] ?? base.serviceLabel}',
        description: '${row['description'] ?? base.description}',
      );
    }
    const requiredIds = ['lite', 'plus', 'pro', 'prime'];
    if (requiredIds.any((id) => !parsedById.containsKey(id))) return false;

    final numericRates = Map<String, dynamic>.from(rates);
    _hourly = _catalogInt(numericRates['hourly'], _hourly);
    _daily = _catalogInt(numericRates['daily'], _daily);
    _weekly = _catalogInt(numericRates['weekly'], _weekly);
    _monthly = _catalogInt(numericRates['monthly'], _monthly);
    _rtoDaily = _catalogInt(numericRates['rtoDaily'], _rtoDaily);
    _rtoMonths = _catalogInt(numericRates['rtoMonths'], _rtoMonths);
    _securityDeposit = _catalogInt(
      numericRates['securityDeposit'],
      _securityDeposit,
    );
    _minimumSecurityDeposit = _catalogInt(
      numericRates['minimumSecurityDeposit'],
      _minimumSecurityDeposit,
    );
    final features = catalog['features'];
    if (features is Map && features['showRentToOwnPromo'] is bool) {
      _showRentToOwnPromo = features['showRentToOwnPromo'] as bool;
    }
    _rentalTiers = requiredIds.map((id) => parsedById[id]!).toList();
    // Lite is the backward-compatible base tier when an older booking call
    // omits a plan ID.
    _daily = parsedById['lite']!.daily;
    _weekly = parsedById['lite']!.weekly;
    _monthly = parsedById['lite']!.monthly;
    return true;
  }

  static RentalTier? rentalTier(String? id) {
    for (final tier in rentalTiers) {
      if (tier.id == id?.trim().toLowerCase()) return tier;
    }
    return null;
  }

  static int rateForDuration(String duration, {String? rentalPlanId}) {
    if (duration == 'Hourly') return hourly;
    return rentalTier(rentalPlanId)?.rateFor(duration) ??
        switch (duration) {
          'Weekly' => weekly,
          'Monthly' => monthly,
          _ => daily,
        };
  }

  static int lowestRate(String duration) {
    if (duration == 'Hourly') return hourly;
    return rentalTiers
        .map((tier) => tier.rateFor(duration))
        .reduce((a, b) => a < b ? a : b);
  }

  static int highestRate(String duration) {
    if (duration == 'Hourly') return hourly;
    return rentalTiers
        .map((tier) => tier.rateFor(duration))
        .reduce((a, b) => a > b ? a : b);
  }

  static String inr(num n) {
    final s = n.round().abs().toString();
    final buf = StringBuffer();
    if (s.length <= 3) {
      return '₹${n.round() < 0 ? '-' : ''}$s';
    }
    final last3 = s.substring(s.length - 3);
    var rest = s.substring(0, s.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    buf.write(n.round() < 0 ? '-₹' : '₹');
    buf.write(groups.join(','));
    buf.write(',$last3');
    return buf.toString();
  }

  static int lowSpeedMonthly(int fleet) => 3000 * fleet;

  static int highSpeedMonthly(int fleet) => 3600 * fleet;

  static Map<String, dynamic> payload() => {
    'hourly': hourly,
    'daily': daily,
    'weekly': weekly,
    'monthly': monthly,
    'rtoDaily': rtoDaily,
    'rtoMonths': rtoMonths,
    'securityDeposit': securityDeposit,
    'rentalPlans': rentalTiers
        .map(
          (tier) => {
            'id': tier.id,
            'name': tier.name,
            'daily': tier.daily,
            'weekly': tier.weekly,
            'monthly': tier.monthly,
            'includedBatterySwaps': tier.includedBatterySwaps,
            'unlimitedBatterySwaps': tier.unlimitedBatterySwaps,
            'batterySwapLabel': tier.swapLabel,
            'serviceLabel': tier.serviceLabel,
          },
        )
        .toList(),
    'gstInclusiveRental': true,
    'currency': 'INR',
  };

  static int amountForDuration(
    String duration, {
    int units = 1,
    String? rentalPlanId,
  }) {
    final u = units < 1 ? 1 : units;
    switch (duration) {
      case 'Hourly':
        return hourly * u;
      case 'Weekly':
        return rateForDuration(duration, rentalPlanId: rentalPlanId) * u;
      case 'Monthly':
        return rateForDuration(duration, rentalPlanId: rentalPlanId) * u;
      case 'Rent to Own':
      case 'Rent To Own':
        return rtoDaily;
      case 'Daily':
        return rateForDuration(duration, rentalPlanId: rentalPlanId) * u;
      default:
        return daily;
    }
  }

  /// Charge the selected eligible plan length after waiving its first day.
  static int firstRideFare(
    String duration, {
    int units = 1,
    String? rentalPlanId,
  }) {
    final listed = amountForDuration(
      duration,
      units: units,
      rentalPlanId: rentalPlanId,
    );
    if (!const {'Daily', 'Weekly', 'Monthly'}.contains(duration)) return listed;
    final dailyRate = rateForDuration('Daily', rentalPlanId: rentalPlanId);
    return (listed - dailyRate).clamp(0, listed).toInt();
  }

  /// Fixed rider-visible refundable deposit.
  static int payableForDuration(
    String duration, {
    int units = 1,
    String? rentalPlanId,
  }) =>
      amountForDuration(duration, units: units, rentalPlanId: rentalPlanId) +
      securityDeposit;

  static GstSplit gstInclusive(num inclusive) {
    final total = _money(inclusive);
    final taxable = _money(total / 1.05);
    final gst = _money(total - taxable);
    final cgst = _money(gst / 2);
    final sgst = _money(gst - cgst);
    return GstSplit(
      taxable: taxable,
      cgst: cgst,
      sgst: sgst,
      gst: gst,
      total: total,
    );
  }
}

double _money(num n) => double.parse(n.toDouble().toStringAsFixed(2));

class RtoAgreement {
  const RtoAgreement({
    required this.nomineeName,
    required this.nomineeRelation,
    required this.guardianName,
    required this.emergencyPhone,
    required this.email,
    required this.address,
    required this.occupation,
    required this.agreed,
  });

  static const relations = [
    'Spouse',
    'Father',
    'Mother',
    'Son',
    'Daughter',
    'Brother',
    'Sister',
    'Other',
  ];

  static final namePattern = RegExp(r"^[A-Za-z][A-Za-z\s'.-]{2,79}$");
  static final phonePattern = RegExp(r'^[6-9]\d{9}$');
  static final emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  final String nomineeName;
  final String nomineeRelation;
  final String guardianName;
  final String emergencyPhone;
  final String email;
  final String address;
  final String occupation;
  final bool agreed;

  String? get validationError {
    if (!namePattern.hasMatch(nomineeName.trim())) {
      return 'Nominee name is required for Rent to Own.';
    }
    if (!relations.contains(nomineeRelation)) {
      return 'Nominee relation is required for Rent to Own.';
    }
    if (!namePattern.hasMatch(guardianName.trim())) {
      return 'Father / guardian name is required for Rent to Own.';
    }
    if (!phonePattern.hasMatch(emergencyPhone.replaceAll(RegExp(r'\D'), ''))) {
      return 'Valid emergency contact number is required for Rent to Own.';
    }
    if (!emailPattern.hasMatch(email.trim().toLowerCase())) {
      return 'Valid email is required for Rent to Own.';
    }
    if (address.trim().length < 12) {
      return 'Permanent address is required for Rent to Own.';
    }
    if (occupation.trim().length < 2) {
      return 'Occupation is required for Rent to Own.';
    }
    if (!agreed) {
      return 'You must accept the Rent to Own ownership agreement.';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'rtoNomineeName': nomineeName.trim(),
    'rtoNomineeRelation': nomineeRelation,
    'rtoGuardianName': guardianName.trim(),
    'rtoEmergencyPhone': emergencyPhone.replaceAll(RegExp(r'\D'), ''),
    'rtoEmail': email.trim().toLowerCase(),
    'rtoPermanentAddress': address.trim(),
    'rtoOccupation': occupation.trim(),
    'rtoAgreementAccepted': agreed,
  };
}

class RideHistoryItem {
  const RideHistoryItem({
    this.bookingId = '',
    this.rideStatus = '',
    this.rentalMode = '',
    this.vehicleId = '',
    this.vehicleModel = '',
    this.hub = '',
    this.city = '',
    this.receivedAmount = 0,
    this.canReview = false,
    this.reviewStars,
  });

  factory RideHistoryItem.fromJson(Map e) {
    return RideHistoryItem(
      bookingId: e['bookingId']?.toString() ?? '',
      rideStatus: e['rideStatus']?.toString() ?? '',
      rentalMode: e['rentalMode']?.toString() ?? '',
      vehicleId: e['vehicleId']?.toString() ?? '',
      vehicleModel: e['vehicleModel']?.toString() ?? '',
      hub: (e['pickupHubName'] ?? e['startHub'])?.toString() ?? '',
      city: (e['pickupCity'] ?? e['city'])?.toString() ?? '',
      receivedAmount: _asDouble(e['receivedAmount']) ?? 0,
      canReview:
          e['canReview'] == true ||
          ((e['reviewStars'] == null) &&
              (e['rideStatus']?.toString().toLowerCase().contains('complete') ==
                  true)),
      reviewStars: (e['reviewStars'] is num)
          ? (e['reviewStars'] as num).toInt()
          : null,
    );
  }

  final String bookingId;
  final String rideStatus;
  final String rentalMode;
  final String vehicleId;
  final String vehicleModel;
  final String hub;
  final String city;
  final double receivedAmount;
  final bool canReview;
  final int? reviewStars;
}

class PaymentReceipt {
  const PaymentReceipt({
    this.transactionId = '',
    this.bookingId = '',
    this.amount = 0,
    this.paymentMethod = '',
    this.invoiceNumber = '',
  });

  factory PaymentReceipt.fromJson(Map e) {
    return PaymentReceipt(
      transactionId: e['transactionId']?.toString() ?? '',
      bookingId: e['bookingId']?.toString() ?? '',
      amount: _asDouble(e['amount']) ?? 0,
      paymentMethod: e['paymentMethod']?.toString() ?? '',
      invoiceNumber: e['invoiceNumber']?.toString() ?? '',
    );
  }

  final String transactionId;
  final String bookingId;
  final double amount;
  final String paymentMethod;
  final String invoiceNumber;
}

class GstSplit {
  const GstSplit({
    required this.taxable,
    required this.cgst,
    required this.sgst,
    required this.gst,
    required this.total,
  });
  final double taxable;
  final double cgst;
  final double sgst;
  final double gst;
  final double total;
}

class PaymentStart {
  const PaymentStart.checkout(this.order, {this.bookEvFlow = false})
    : booking = null,
      wallet = false;
  const PaymentStart.settled({required this.booking, this.wallet = false})
    : order = null,
      bookEvFlow = false;
  const PaymentStart.bookEv({this.order, this.booking})
    : wallet = false,
      bookEvFlow = true;

  final RazorpayOrder? order;
  final RiderBooking? booking;
  final bool wallet;
  final bool bookEvFlow;

  bool get needsCheckout =>
      order != null &&
      order!.keyId.startsWith('rzp_') &&
      order!.orderId.startsWith('order_');

  /// Same as Book EV: open Checkout only with a real Razorpay order_id.
  bool get shouldOpenCheckoutSheet => !wallet && needsCheckout;
}

class ReceiptDeliveryResult {
  const ReceiptDeliveryResult({required this.channels});
  final List<String> channels;
}

class RefundStart {
  const RefundStart({
    required this.ok,
    required this.message,
    this.order,
    this.refundId = '',
  });

  final bool ok;
  final String message;
  final RazorpayOrder? order;
  final String refundId;

  bool get needsCheckout =>
      order != null &&
      order!.keyId.startsWith('rzp_') &&
      order!.orderId.startsWith('order_');
}

class SupportTicket {
  const SupportTicket({
    this.ticketId = '',
    this.bookingId = '',
    this.category = '',
    this.status = '',
    this.description = '',
    this.adminRemarks = '',
  });

  factory SupportTicket.fromJson(Map e) {
    return SupportTicket(
      ticketId: e['ticketId']?.toString() ?? '',
      bookingId: e['bookingId']?.toString() ?? '',
      category: e['category']?.toString() ?? '',
      status: e['status']?.toString() ?? '',
      description: e['description']?.toString() ?? '',
      adminRemarks:
          (e['adminRemarks'] ?? e['supportReply'] ?? e['adminReply'])
              ?.toString() ??
          '',
    );
  }

  final String ticketId;
  final String bookingId;
  final String category;
  final String status;
  final String description;
  final String adminRemarks;
}

class EvuddyCity {
  const EvuddyCity({required this.id, required this.name, required this.state});
  final String id;
  final String name;
  final String state;
}

class EvuddyHub {
  const EvuddyHub({
    required this.id,
    required this.name,
    required this.code,
    required this.location,
    required this.city,
    this.latitude,
    this.longitude,
  });

  factory EvuddyHub.fromJson(Map e) {
    return EvuddyHub(
      id: e['_id']?.toString() ?? '',
      name: e['hubName']?.toString() ?? '',
      code: e['hubCode']?.toString() ?? '',
      location: e['hubLocation']?.toString() ?? '',
      city: e['city']?.toString() ?? '',
      latitude: _asDouble(e['latitude']),
      longitude: _asDouble(e['longitude']),
    );
  }

  final String id;
  final String name;
  final String code;
  final String location;
  final String city;
  final double? latitude;
  final double? longitude;

  String get mapsQuery {
    final lat = latitude;
    final lng = longitude;
    if (lat != null &&
        lng != null &&
        lat >= 6 &&
        lat <= 37 &&
        lng >= 68 &&
        lng <= 98) {
      return '$lat,$lng';
    }
    return [name, location, city].where((s) => s.isNotEmpty).join(', ');
  }
}

class EvuddyVehicle {
  const EvuddyVehicle({
    required this.id,
    required this.vehicleId,
    required this.registrationNumber,
    required this.vehicleModel,
    required this.currentHub,
    required this.batteryPercentage,
    this.hourlyRate,
    this.dailyRate,
    this.securityDeposit,
    this.vehicleStatus = 'Available',
    this.latitude,
    this.longitude,
  });

  factory EvuddyVehicle.fromJson(Map e) {
    final vid = e['vehicleId']?.toString() ?? e['_id']?.toString() ?? '';
    return EvuddyVehicle(
      id: e['_id']?.toString() ?? vid,
      vehicleId: vid,
      registrationNumber:
          e['registrationNumber']?.toString() ??
          e['vehicleNumber']?.toString() ??
          '',
      vehicleModel: e['vehicleModel']?.toString() ?? 'Evuddy Electric Scooter',
      currentHub: e['currentHub']?.toString() ?? '',
      batteryPercentage: _asDouble(e['batteryPercentage']),
      hourlyRate: _asDouble(e['hourlyRate']),
      dailyRate: _asDouble(e['dailyRate']),
      securityDeposit: _asDouble(e['securityDeposit']),
      vehicleStatus: e['vehicleStatus']?.toString() ?? 'Available',
      latitude: _asDouble(
        e['latitude'] ?? e['gpsLat'] ?? e['lat'] ?? e['lastLatitude'],
      ),
      longitude: _asDouble(
        e['longitude'] ?? e['gpsLng'] ?? e['lng'] ?? e['lastLongitude'],
      ),
    );
  }

  final String id;
  final String vehicleId;
  final String registrationNumber;
  final String vehicleModel;
  final String currentHub;
  final double? batteryPercentage;
  final double? hourlyRate;
  final double? dailyRate;
  final double? securityDeposit;
  final String vehicleStatus;
  final double? latitude;
  final double? longitude;

  bool get hasGps {
    final lat = latitude;
    final lng = longitude;
    return lat != null &&
        lng != null &&
        lat >= 6 &&
        lat <= 37 &&
        lng >= 68 &&
        lng <= 98;
  }

  /// Same as evuddy.com Book EV: Available, or blank from a public list.
  bool get isBookable {
    final s = vehicleStatus.trim().toLowerCase();
    return s.isEmpty || s == 'available';
  }

  String get displayId => vehicleId.isNotEmpty
      ? vehicleId
      : (registrationNumber.isNotEmpty ? registrationNumber : vehicleModel);
}

/// Hub codes like `01` match `1`, and names/locations match as on the website.
bool hubMatches(String currentHub, EvuddyHub hub) {
  final aliases = [
    hub.name,
    hub.code,
    hub.location,
    hub.city,
  ].map((s) => s.trim().toLowerCase()).where((s) => s.isNotEmpty).toList();
  final t = currentHub.trim().toLowerCase();
  if (t.isEmpty) return true;
  for (final a in aliases) {
    if (t == a || t.contains(a) || a.contains(t)) return true;
    final n1 = num.tryParse(t);
    final n2 = num.tryParse(a);
    if (n1 != null && n2 != null && n1 == n2) return true;
  }
  return false;
}

class MineBookings {
  const MineBookings({this.active, this.lastCompleted});
  final RiderBooking? active;
  final RiderBooking? lastCompleted;
}

class RideReview {
  const RideReview({
    this.reviewId = '',
    this.bookingId = '',
    this.stars = 5,
    this.vehicleStars = 5,
    this.hubStars = 5,
    this.comment = '',
    this.status = '',
    this.staffReply = '',
    this.wouldRecommend = true,
  });

  factory RideReview.fromJson(Map e) {
    return RideReview(
      reviewId: e['reviewId']?.toString() ?? '',
      bookingId: e['bookingId']?.toString() ?? '',
      stars: (e['stars'] as num?)?.round() ?? 5,
      vehicleStars: (e['vehicleStars'] as num?)?.round() ?? 5,
      hubStars: (e['hubStars'] as num?)?.round() ?? 5,
      comment: e['comment']?.toString() ?? '',
      status: e['status']?.toString() ?? '',
      staffReply: e['staffReply']?.toString() ?? '',
      wouldRecommend: e['wouldRecommend'] != false,
    );
  }

  final String reviewId;
  final String bookingId;
  final int stars;
  final int vehicleStars;
  final int hubStars;
  final String comment;
  final String status;
  final String staffReply;
  final bool wouldRecommend;

  bool get saved => reviewId.isNotEmpty;
}

class RiderBooking {
  const RiderBooking({
    this.mongoId = '',
    this.bookingId = '',
    this.rentalMode = '',
    this.rentalPlanId = '',
    this.rentalPlanName = '',
    this.rentalPaymentMode = 'UPFRONT',
    this.scheduledDue,
    this.nextRentalDueAt = '',
    this.rentalContinuationRequired = false,
    this.paymentStatus = '',
    this.paymentMode = '',
    this.cashAtYardRequestedAt = '',
    this.rideStatus = '',
    this.pendingAmount = 0,
    this.receivedAmount = 0,
    this.paymentDue = 0,
    this.rateApplied = 0,
    this.gstAmount = 0,
    this.rentalUnits = 1,
    this.serverPickupPaymentTopUp,
    this.pickupOtp = '',
    this.rideEndOtp = '',
    this.pickupOtpVerified = false,
    this.vehicleId = '',
    this.vehicleModel = '',
    this.vehicleNumber = '',
    this.startHub = '',
    this.pickupHubName = '',
    this.city = '',
    this.securityDeposit = 0,
    this.securityDepositRequired = 2500.0,
    this.securityDepositHeld = 0,
    this.securityDepositCollected = 0,
    this.securityDepositPending = 0,
    this.securityDepositRefunded = false,
    this.latitude,
    this.longitude,
    this.razorpayPaymentId = '',
    this.message = '',
    this.completedAtMs = 0,
    this.rentalEndDate,
    this.rentalHours = 1,
    this.firstRideFree = false,
    this.referralRewardDaysApplied = 0,
    this.referralRentalDiscountAmount = 0,
    this.batterySwapsIncluded = 0,
    this.batterySwapsUsed = 0,
    this.batterySwapsUnlimited = false,
  });

  factory RiderBooking.fromJson(Map e) {
    final nested = e['data'];
    final booking = e['booking'];
    final m = nested is Map ? nested : (booking is Map ? booking : e);
    var pending =
        _asDouble(
          m['pendingAmount'] ??
              e['pendingAmount'] ??
              m['remainingAmount'] ??
              e['remainingAmount'],
        ) ??
        0;
    final topRemaining =
        _asDouble(e['remainingAmount'] ?? e['pendingAmount']) ?? 0;
    if (pending <= 0.009 && topRemaining > 0.009) pending = topRemaining;
    final received =
        _asDouble(
          m['receivedAmount'] ??
              e['receivedAmount'] ??
              e['paidAmount'] ??
              m['paidAmount'],
        ) ??
        0;
    final billed = _asDouble(m['paymentDue'] ?? e['paymentDue']) ?? 0;
    final depositRequired =
        _asDouble(
          m['securityDepositRequired'] ??
              m['securityDeposit'] ??
              e['securityDeposit'],
        ) ??
        CatalogRates.securityDeposit.toDouble();
    final depositHeld =
        _asDouble(m['securityDepositHeld'] ?? e['securityDepositHeld']) ?? 0;
    final isFirstRideFree =
        m['firstRideFree'] == true || e['firstRideFree'] == true;
    final rateApplied = _asDouble(m['rateApplied'] ?? e['rateApplied']) ?? 0;
    final totalAmount = _asDouble(m['totalAmount'] ?? e['totalAmount']) ?? 0;
    final gstAmount = _asDouble(m['gstAmount'] ?? e['gstAmount']) ?? 0;
    final hasRentalBreakdown =
        m['rateApplied'] != null ||
        e['rateApplied'] != null ||
        m['totalAmount'] != null ||
        e['totalAmount'] != null ||
        gstAmount > 0;
    final rentalCharge = hasRentalBreakdown
        ? (rateApplied > 0 ? rateApplied : totalAmount) + gstAmount
        : (isFirstRideFree
              ? 0.0
              : (billed - depositRequired).clamp(0, 1e12).toDouble());
    final calculatedDepositCollected = (received - rentalCharge)
        .clamp(0, depositRequired)
        .toDouble();
    final depositCollected =
        _asDouble(
          m['securityDepositCollected'] ?? e['securityDepositCollected'],
        ) ??
        depositHeld
            .clamp(0, depositRequired)
            .toDouble()
            .clamp(calculatedDepositCollected, depositRequired)
            .toDouble();
    final depositPending =
        _asDouble(m['securityDepositPending'] ?? e['securityDepositPending']) ??
        (depositRequired - depositCollected).clamp(0, 1e12).toDouble();
    final lat = _asDouble(
      m['latitude'] ?? m['gpsLat'] ?? m['lat'] ?? e['latitude'] ?? e['gpsLat'],
    );
    final lng = _asDouble(
      m['longitude'] ??
          m['gpsLng'] ??
          m['lng'] ??
          e['longitude'] ??
          e['gpsLng'],
    );
    final completedAtMs = _bookingTimeMs(
      m['completedAt'] ??
          m['actualRideEnd'] ??
          e['completedAt'] ??
          e['actualRideEnd'],
    );
    final rentalEndMs = _bookingTimeMs(
      m['rentalEndDate'] ?? e['rentalEndDate'],
    );
    return RiderBooking(
      mongoId:
          m['_id']?.toString() ??
          m['id']?.toString() ??
          e['bookingMongoId']?.toString() ??
          e['_id']?.toString() ??
          '',
      bookingId: m['bookingId']?.toString() ?? e['bookingId']?.toString() ?? '',
      rentalMode: m['rentalMode']?.toString() ?? '',
      rentalPlanId: m['rentalPlanId']?.toString() ?? '',
      rentalPlanName: m['rentalPlanName']?.toString() ?? '',
      rentalPaymentMode: (m['rentalPaymentMode'] ?? e['rentalPaymentMode'])?.toString() ?? 'UPFRONT',
      scheduledDue: m['rentalPayment'] is Map ? _asDouble((m['rentalPayment'] as Map)['dueNow']) : null,
      nextRentalDueAt: m['rentalPayment'] is Map ? ((m['rentalPayment'] as Map)['nextDueAt']?.toString() ?? '') : '',
      rentalContinuationRequired: m['rentalPayment'] is Map && (m['rentalPayment'] as Map)['continuationRequired'] == true,
      paymentStatus:
          (m['paymentStatus'] ?? e['paymentStatus'])?.toString() ?? '',
      paymentMode:
          (m['paymentMode'] ??
                  e['paymentMode'] ??
                  m['paymentMethod'] ??
                  e['paymentMethod'])
              ?.toString() ??
          '',
      cashAtYardRequestedAt:
          (m['cashAtYardRequestedAt'] ?? e['cashAtYardRequestedAt'])
                  ?.toString() ??
              '',
      rideStatus: (m['rideStatus'] ?? e['rideStatus'])?.toString() ?? '',
      pendingAmount: pending,
      receivedAmount: received,
      paymentDue: billed,
      rateApplied: rateApplied,
      gstAmount: gstAmount,
      rentalUnits: (_asDouble(m['rentalUnits'] ?? e['rentalUnits']) ?? 1)
          .round()
          .clamp(1, BookingEndSchedule.maxUnits((m['rentalMode'] ?? e['rentalMode'])?.toString() ?? 'Daily'))
          .toInt(),
      serverPickupPaymentTopUp: _asDouble(
        m['pickupPaymentTopUp'] ?? e['pickupPaymentTopUp'],
      ),
      pickupOtp:
          (m['pickupOTP'] ?? m['pickupOtp'] ?? e['pickupOTP'] ?? e['pickupOtp'])
              ?.toString() ??
          '',
      rideEndOtp:
          (m['rideEndOTP'] ??
                  m['rideEndOtp'] ??
                  e['rideEndOTP'] ??
                  e['rideEndOtp'])
              ?.toString() ??
          '',
      pickupOtpVerified:
          m['pickupOTPVerified'] == true || e['pickupOTPVerified'] == true,
      vehicleId: m['vehicleId']?.toString() ?? '',
      vehicleModel: m['vehicleModel']?.toString() ?? '',
      vehicleNumber:
          (m['vehicleNumber'] ?? m['registrationNumber'])?.toString() ?? '',
      startHub: m['startHub']?.toString() ?? '',
      pickupHubName: m['pickupHubName']?.toString() ?? '',
      city: (m['pickupCity'] ?? m['city'])?.toString() ?? '',
      securityDeposit: depositRequired,
      securityDepositRequired: depositRequired,
      securityDepositHeld: depositHeld,
      securityDepositCollected: depositCollected,
      securityDepositPending: depositPending,
      securityDepositRefunded:
          m['securityDepositRefunded'] == true ||
          e['securityDepositRefunded'] == true,
      latitude: lat,
      longitude: lng,
      razorpayPaymentId:
          (m['razorpayPaymentId'] ??
                  m['razorpay_payment_id'] ??
                  e['razorpayPaymentId'] ??
                  e['razorpay_payment_id'])
              ?.toString() ??
          '',
      message: e['message']?.toString() ?? '',
      completedAtMs: completedAtMs > 0
          ? completedAtMs
          : _bookingTimeMs(m['updatedAt'] ?? e['updatedAt']),
      rentalEndDate: rentalEndMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(rentalEndMs)
          : null,
      rentalHours: (_asDouble(m['rentalHours'] ?? e['rentalHours']) ?? 1)
          .round()
          .clamp(1, 72)
          .toInt(),
      firstRideFree: m['firstRideFree'] == true || e['firstRideFree'] == true,
      referralRewardDaysApplied:
          _asDouble(m['referralRewardDaysApplied'] ?? e['referralRewardDaysApplied']) ?? 0,
      referralRentalDiscountAmount:
          _asDouble(m['referralRentalDiscountAmount'] ?? e['referralRentalDiscountAmount']) ?? 0,
      batterySwapsIncluded:
          (_asDouble(m['batterySwapsIncluded'] ?? e['batterySwapsIncluded']) ??
                  0)
              .floor()
              .clamp(0, 10000)
              .toInt(),
      batterySwapsUsed:
          (_asDouble(m['batterySwapsUsed'] ?? e['batterySwapsUsed']) ?? 0)
              .floor()
              .clamp(0, 10000)
              .toInt(),
      batterySwapsUnlimited:
          m['batterySwapsUnlimited'] == true ||
          e['batterySwapsUnlimited'] == true,
    );
  }

  static int _bookingTimeMs(Object? raw) {
    if (raw == null) return 0;
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    final parsed = DateTime.tryParse(raw.toString());
    return parsed?.millisecondsSinceEpoch ?? 0;
  }

  static const _presentCompletedMs = 2 * 60 * 60 * 1000;

  static bool isRecentCompleted(RiderBooking? booking) {
    if (booking == null || !booking.completed) return false;
    final at = booking.completedAtMs;
    if (at <= 0) return true;
    return DateTime.now().millisecondsSinceEpoch - at <= _presentCompletedMs;
  }

  final String mongoId;
  final String bookingId;
  final String rentalMode;
  final String rentalPlanId;
  final String rentalPlanName;
  final String rentalPaymentMode;
  final double? scheduledDue;
  final String nextRentalDueAt;
  final bool rentalContinuationRequired;
  final String paymentStatus;
  final String paymentMode;
  final String cashAtYardRequestedAt;
  final String rideStatus;
  final double pendingAmount;
  final double receivedAmount;
  final double paymentDue;
  final double rateApplied;
  final double gstAmount;
  final int rentalUnits;
  final double? serverPickupPaymentTopUp;
  final String pickupOtp;
  final String rideEndOtp;
  final bool pickupOtpVerified;
  final String vehicleId;
  final String vehicleModel;
  final String vehicleNumber;
  final String startHub;
  final String pickupHubName;
  final String city;
  final double securityDeposit;
  final double securityDepositRequired;
  final double securityDepositHeld;
  final double securityDepositCollected;
  final double securityDepositPending;
  final bool securityDepositRefunded;
  final double? latitude;
  final double? longitude;
  final String razorpayPaymentId;
  final String message;
  final int completedAtMs;
  final DateTime? rentalEndDate;
  final int rentalHours;
  final bool firstRideFree;
  final double referralRewardDaysApplied;
  final double referralRentalDiscountAmount;
  final int batterySwapsIncluded;
  final int batterySwapsUsed;
  final bool batterySwapsUnlimited;

  bool get isOpenRide {
    if (mongoId.isEmpty || bookingId.isEmpty || vehicleId.isEmpty) return false;
    if (cancelled || completed) return false;
    const liveRide = {
      'booked',
      'reserved',
      'payment pending',
      'ready for pickup',
      'in ride',
    };
    final ride = rideStatus.trim().toLowerCase();
    if (liveRide.contains(ride)) return true;
    final pay = paymentStatus.toLowerCase();
    return pay == 'pending' || pay == 'partial';
  }

  bool get paymentSettled => receivedAmount > 0.009 && due <= 0.009;

  bool get markedFullyPaid {
    final p = paymentStatus.toLowerCase();
    final m = paymentMode.toLowerCase();
    if (p.contains('pending') ||
        p.contains('partial') ||
        p.contains('unpaid')) {
      return false;
    }
    if (p == 'paid' ||
        p.contains('captured') ||
        p.contains('success') ||
        p.contains('settled') ||
        p.contains('complete')) {
      return true;
    }
    if (m.contains('cash') &&
        (p.contains('paid') ||
            p.contains('cash') ||
            p.contains('complete') ||
            p.isEmpty)) {
      return pendingAmount <= 0.009;
    }
    return false;
  }

  bool get paidWithCash {
    final blob = '$paymentMode $paymentStatus'.toLowerCase();
    return blob.contains('cash');
  }

  /// Remaining Razorpay due — same rules as evuddy.com (`pendingAmount` /
  /// `remainingAmount`, else `paymentDue` minus already received).
  /// Cash / Paid with no leftover pending is treated as ₹0 so the start/end
  /// slider and ride-end OTP can appear after yard or UPI settlement.
  double get due {
    if (markedFullyPaid && pendingAmount <= 0.009) return 0;
    if (pendingAmount > 0.009) return pendingAmount;
    if (paymentDue > 0.009) {
      if (receivedAmount > 0.009 && paymentDue > receivedAmount + 0.009) {
        return paymentDue - receivedAmount;
      }
      if (markedFullyPaid) return 0;
      if (receivedAmount > 0.009 &&
          (paymentDue - receivedAmount).abs() <= 0.009) {
        return 0;
      }
      return paymentDue;
    }
    return 0;
  }

  bool get hasPickupOtp => pickupOtp.isNotEmpty;

  double get totalPayable {
    if (paymentDue > 0.009) return paymentDue;
    final total = receivedAmount + pendingAmount;
    return total > 0.009 ? total : 0;
  }

  double get pickupPaymentThreshold {
    final total = totalPayable;
    if (total <= 0.009) return 0;
    final serverTopUp = serverPickupPaymentTopUp;
    if (serverTopUp != null) {
      return (receivedAmount + serverTopUp).clamp(0, total).toDouble();
    }
    if (isRentToOwn) return total;
    final requiredDeposit = securityDepositRequired > 0.009
        ? securityDepositRequired
        : CatalogRates.securityDeposit.toDouble();
    final minimumDeposit = CatalogRates.minimumSecurityDeposit
        .toDouble()
        .clamp(0, requiredDeposit)
        .toDouble();
    final explicitRental = rateApplied + gstAmount;
    final rentalCharge = explicitRental > 0.009
        ? explicitRental
        : paymentDue > 0.009
        ? (total - requiredDeposit).clamp(0, 1e12).toDouble()
        : (firstRideFree ? 0.0 : total);
    final actualDeposit = securityDepositHeld;
    final depositToSecure =
        actualDeposit >= minimumDeposit && actualDeposit < requiredDeposit
        ? actualDeposit
        : minimumDeposit;
    return (rentalCharge + depositToSecure).clamp(0, total).toDouble();
  }

  double get pickupPaymentTopUp {
    final serverTopUp = serverPickupPaymentTopUp;
    if (serverTopUp != null) {
      final available = due > 0.009 ? due : totalPayable;
      return serverTopUp.clamp(0.0, available).toDouble();
    }
    return (pickupPaymentThreshold - receivedAmount).clamp(0, due).toDouble();
  }

  bool get pickupPaymentMet {
    final serverTopUp = serverPickupPaymentTopUp;
    if (serverTopUp != null) return serverTopUp <= 0.009;
    return pickupPaymentThreshold > 0.009 &&
        receivedAmount + 0.009 >= pickupPaymentThreshold;
  }

  bool get isRemainingPayment => pickupPaymentMet;

  /// Lock the final balance after the pickup payment threshold is met.
  bool get isDeferredRental => const {'DAILY', 'PERIOD_END', 'TERM_END'}.contains(rentalPaymentMode);
  bool get isPeriodicRental => const {'DAILY', 'PERIOD_END'}.contains(rentalPaymentMode);
  bool get remainingPayLocked => isRentToOwn || (!isDeferredRental && isRemainingPayment);

  /// A regular ride must be paid in full before pickup; first-ride-free needs its deposit.
  double get suggestedPayRupees {
    if (due <= 0.009) return 0;
    return due;
  }

  bool get completed {
    final s = rideStatus.toLowerCase();
    return s.contains('complete') ||
        s.contains('ended') ||
        s.contains('returned') ||
        s.contains('closed') ||
        s.contains('finish');
  }

  bool get cancelled {
    final s = rideStatus.toLowerCase();
    return s.contains('cancel');
  }

  /// Yard has accepted pickup OTP. Rider still swipes start (same as evuddy.com).
  bool get readyForPickup {
    final s = rideStatus.toLowerCase();
    return pickupOtpVerified ||
        s == 'ready for pickup' ||
        s.contains('ready for pickup');
  }

  /// Live ride only after rider-start — pickup verified is not In Ride.
  bool get inRide {
    final s = rideStatus.toLowerCase().trim();
    if (completed || cancelled) return false;
    return s == 'in ride' ||
        s == 'ongoing' ||
        s == 'started' ||
        s.contains('in-ride');
  }

  bool get isRentToOwn {
    final m = rentalMode.toLowerCase();
    return m.contains('own') || m.contains('rto');
  }

  RentalTier? get batteryRentalTier {
    final byId = CatalogRates.rentalTier(rentalPlanId);
    if (byId != null) return byId;
    for (final tier in CatalogRates.rentalTiers) {
      if (tier.name.toLowerCase() == rentalPlanName.toLowerCase()) {
        return tier;
      }
    }
    return null;
  }

  int get batterySwapAllowance => batterySwapsIncluded > 0
      ? batterySwapsIncluded
      : (batteryRentalTier?.includedBatterySwaps ?? 0);

  bool get hasUnlimitedBatterySwaps =>
      batterySwapsUnlimited ||
      (batteryRentalTier?.unlimitedBatterySwaps ?? false);

  bool get batterySwapsArePayPerUse =>
      rentalPlanId.trim().toLowerCase() == 'prime' ||
      rentalPlanName.toLowerCase().contains('prime');

  bool get canRecordBatterySwap =>
      hasUnlimitedBatterySwaps ||
      batterySwapsArePayPerUse ||
      batterySwapsUsed < batterySwapAllowance;

  RiderBooking copy({
    String? rideEndOtp,
    String? rideStatus,
    String? pickupOtp,
    String? message,
    String? cashAtYardRequestedAt,
    bool? pickupOtpVerified,
    int? batterySwapsUsed,
  }) {
    return RiderBooking(
      mongoId: mongoId,
      bookingId: bookingId,
      rentalMode: rentalMode,
      rentalPlanId: rentalPlanId,
      rentalPlanName: rentalPlanName,
      rentalPaymentMode: rentalPaymentMode,
      scheduledDue: scheduledDue,
      nextRentalDueAt: nextRentalDueAt,
      rentalContinuationRequired: rentalContinuationRequired,
      paymentStatus: paymentStatus,
      paymentMode: paymentMode,
      cashAtYardRequestedAt:
          cashAtYardRequestedAt ?? this.cashAtYardRequestedAt,
      rideStatus: rideStatus ?? this.rideStatus,
      pendingAmount: pendingAmount,
      receivedAmount: receivedAmount,
      paymentDue: paymentDue,
      rateApplied: rateApplied,
      gstAmount: gstAmount,
      rentalUnits: rentalUnits,
      serverPickupPaymentTopUp: serverPickupPaymentTopUp,
      pickupOtp: pickupOtp ?? this.pickupOtp,
      rideEndOtp: rideEndOtp ?? this.rideEndOtp,
      pickupOtpVerified: pickupOtpVerified ?? this.pickupOtpVerified,
      vehicleId: vehicleId,
      vehicleModel: vehicleModel,
      vehicleNumber: vehicleNumber,
      startHub: startHub,
      pickupHubName: pickupHubName,
      city: city,
      securityDeposit: securityDeposit,
      securityDepositRequired: securityDepositRequired,
      securityDepositHeld: securityDepositHeld,
      securityDepositCollected: securityDepositCollected,
      securityDepositPending: securityDepositPending,
      securityDepositRefunded: securityDepositRefunded,
      latitude: latitude,
      longitude: longitude,
      razorpayPaymentId: razorpayPaymentId,
      message: message ?? this.message,
      completedAtMs: completedAtMs,
      rentalEndDate: rentalEndDate,
      rentalHours: rentalHours,
      firstRideFree: firstRideFree,
      referralRewardDaysApplied: referralRewardDaysApplied,
      referralRentalDiscountAmount: referralRentalDiscountAmount,
      batterySwapsIncluded: batterySwapsIncluded,
      batterySwapsUsed: batterySwapsUsed ?? this.batterySwapsUsed,
      batterySwapsUnlimited: batterySwapsUnlimited,
    );
  }

  Map<String, dynamic> toJson() => {
    'mongoId': mongoId,
    '_id': mongoId,
    'bookingId': bookingId,
    'rentalMode': rentalMode,
    'rentalPlanId': rentalPlanId,
    'rentalPlanName': rentalPlanName,
    'rentalPaymentMode': rentalPaymentMode,
    if (scheduledDue != null) 'rentalPayment': {'dueNow': scheduledDue, 'nextDueAt': nextRentalDueAt, 'continuationRequired': rentalContinuationRequired},
    'paymentStatus': paymentStatus,
    'paymentMode': paymentMode,
    'cashAtYardRequestedAt': cashAtYardRequestedAt,
    'rideStatus': rideStatus,
    'pendingAmount': pendingAmount,
    'receivedAmount': receivedAmount,
    'paymentDue': paymentDue,
    'rateApplied': rateApplied,
    'gstAmount': gstAmount,
    'rentalUnits': rentalUnits,
    if (serverPickupPaymentTopUp != null)
      'pickupPaymentTopUp': serverPickupPaymentTopUp,
    'pickupOTP': pickupOtp,
    'rideEndOTP': rideEndOtp,
    'pickupOTPVerified': pickupOtpVerified,
    'vehicleId': vehicleId,
    'vehicleModel': vehicleModel,
    'vehicleNumber': vehicleNumber,
    'startHub': startHub,
    'pickupHubName': pickupHubName,
    'city': city,
    'securityDeposit': securityDeposit,
    'securityDepositRequired': securityDepositRequired,
    'securityDepositHeld': securityDepositHeld,
    'securityDepositCollected': securityDepositCollected,
    'securityDepositPending': securityDepositPending,
    'securityDepositRefunded': securityDepositRefunded,
    'latitude': latitude,
    'longitude': longitude,
    'razorpayPaymentId': razorpayPaymentId,
    'message': message,
    'rentalEndDate': rentalEndDate?.toIso8601String(),
    'rentalHours': rentalHours,
    'firstRideFree': firstRideFree,
    'referralRewardDaysApplied': referralRewardDaysApplied,
    'referralRentalDiscountAmount': referralRentalDiscountAmount,
    'batterySwapsIncluded': batterySwapsIncluded,
    'batterySwapsUsed': batterySwapsUsed,
    'batterySwapsUnlimited': batterySwapsUnlimited,
  };

  RiderBooking mergedWith(RiderBooking live) {
    final preferLive = live.receivedAmount + 0.009 >= receivedAmount;
    return RiderBooking(
      mongoId: live.mongoId.isNotEmpty ? live.mongoId : mongoId,
      bookingId: live.bookingId.isNotEmpty ? live.bookingId : bookingId,
      rentalMode: live.rentalMode.isNotEmpty ? live.rentalMode : rentalMode,
      rentalPlanId: live.rentalPlanId.isNotEmpty
          ? live.rentalPlanId
          : rentalPlanId,
      rentalPlanName: live.rentalPlanName.isNotEmpty
          ? live.rentalPlanName
          : rentalPlanName,
      rentalPaymentMode: live.scheduledDue != null
          ? live.rentalPaymentMode : rentalPaymentMode,
      scheduledDue: live.scheduledDue ?? scheduledDue,
      nextRentalDueAt: live.nextRentalDueAt.isNotEmpty ? live.nextRentalDueAt : nextRentalDueAt,
      rentalContinuationRequired: live.scheduledDue != null
          ? live.rentalContinuationRequired : rentalContinuationRequired,
      paymentStatus: live.paymentStatus.isNotEmpty
          ? live.paymentStatus
          : paymentStatus,
      paymentMode: live.paymentMode.isNotEmpty ? live.paymentMode : paymentMode,
      // The live booking is authoritative here: an empty value means the rider
      // switched back to online payment and the server cleared the request.
      cashAtYardRequestedAt: live.cashAtYardRequestedAt,
      rideStatus: live.rideStatus.isNotEmpty ? live.rideStatus : rideStatus,
      pendingAmount: preferLive ? live.pendingAmount : pendingAmount,
      receivedAmount: preferLive ? live.receivedAmount : receivedAmount,
      paymentDue: live.paymentDue > 0.009 ? live.paymentDue : paymentDue,
      rateApplied: live.rateApplied > 0.009 ? live.rateApplied : rateApplied,
      gstAmount: live.gstAmount > 0.009 ? live.gstAmount : gstAmount,
      rentalUnits: live.rentalUnits > 1 ? live.rentalUnits : rentalUnits,
      serverPickupPaymentTopUp:
          live.serverPickupPaymentTopUp ?? serverPickupPaymentTopUp,
      pickupOtp: live.pickupOtp.isNotEmpty ? live.pickupOtp : pickupOtp,
      rideEndOtp: live.rideEndOtp.isNotEmpty ? live.rideEndOtp : rideEndOtp,
      pickupOtpVerified: live.pickupOtpVerified || pickupOtpVerified,
      vehicleId: live.vehicleId.isNotEmpty ? live.vehicleId : vehicleId,
      vehicleModel: live.vehicleModel.isNotEmpty
          ? live.vehicleModel
          : vehicleModel,
      vehicleNumber: live.vehicleNumber.isNotEmpty
          ? live.vehicleNumber
          : vehicleNumber,
      startHub: live.startHub.isNotEmpty ? live.startHub : startHub,
      pickupHubName: live.pickupHubName.isNotEmpty
          ? live.pickupHubName
          : pickupHubName,
      city: live.city.isNotEmpty ? live.city : city,
      securityDeposit: live.securityDeposit > 0.009
          ? live.securityDeposit
          : securityDeposit,
      securityDepositRequired: live.securityDepositRequired > 0.009
          ? live.securityDepositRequired
          : securityDepositRequired,
      securityDepositHeld: live.securityDepositRefunded
          ? 0
          : (live.securityDepositHeld > 0.009 || preferLive
                ? live.securityDepositHeld
                : securityDepositHeld),
      securityDepositCollected:
          live.securityDepositCollected > 0.009 || preferLive
          ? live.securityDepositCollected
          : securityDepositCollected,
      securityDepositPending: live.securityDepositRefunded || preferLive
          ? live.securityDepositPending
          : securityDepositPending,
      securityDepositRefunded:
          live.securityDepositRefunded || securityDepositRefunded,
      latitude: live.latitude ?? latitude,
      longitude: live.longitude ?? longitude,
      razorpayPaymentId: live.razorpayPaymentId.isNotEmpty
          ? live.razorpayPaymentId
          : razorpayPaymentId,
      message: message.isNotEmpty ? message : live.message,
      completedAtMs: live.completedAtMs > 0
          ? live.completedAtMs
          : completedAtMs,
      rentalEndDate: live.rentalEndDate ?? rentalEndDate,
      rentalHours: live.rentalHours > 0 ? live.rentalHours : rentalHours,
      firstRideFree: live.firstRideFree,
      referralRewardDaysApplied: live.referralRewardDaysApplied,
      referralRentalDiscountAmount: live.referralRentalDiscountAmount,
      batterySwapsIncluded: live.batterySwapsIncluded > 0
          ? live.batterySwapsIncluded
          : batterySwapsIncluded,
      batterySwapsUsed: live.batterySwapsUsed > batterySwapsUsed
          ? live.batterySwapsUsed
          : batterySwapsUsed,
      batterySwapsUnlimited:
          live.batterySwapsUnlimited || batterySwapsUnlimited,
    );
  }
}

class RazorpayOrder {
  const RazorpayOrder({
    required this.keyId,
    required this.orderId,
    required this.amount,
    required this.currency,
    this.name = 'Evuddy',
    this.image,
  });

  factory RazorpayOrder.fromJson(Map e) {
    final data = e['data'] is Map ? e['data'] as Map : const {};
    final booking = e['booking'] is Map ? e['booking'] as Map : const {};
    String pick(List<String> keys) {
      for (final k in keys) {
        for (final src in [e, data, booking]) {
          final v = src[k];
          if (v != null && v.toString().trim().isNotEmpty) {
            return v.toString().trim();
          }
        }
      }
      return '';
    }

    String pickKey() {
      final raw = pick([
        'keyId',
        'key',
        'key_id',
        'razorpayKeyId',
        'razorpay_key',
      ]);
      return raw.startsWith('rzp_') ? raw : '';
    }

    String pickOrder() {
      for (final k in ['orderId', 'order_id']) {
        final raw = pick([k]);
        if (raw.startsWith('order_')) return raw;
      }
      return '';
    }

    final name = pick(['name', 'merchantName', 'businessName']);
    return RazorpayOrder(
      keyId: pickKey(),
      orderId: pickOrder(),
      amount: _asDouble(e['amount']) ?? _asDouble(data['amount']) ?? 0,
      currency: pick(['currency']).isEmpty ? 'INR' : pick(['currency']),
      name: name.isEmpty ? 'Shubhrax Mobility Limited' : name,
      image: pick(['image']).isEmpty ? null : pick(['image']),
    );
  }

  final String keyId;
  final String orderId;
  final double amount;
  final String currency;
  final String name;
  final String? image;

  /// Razorpay Checkout wants paise. Live create-order may return paise or rupees.
  int amountPaise(double rupeesPaid) {
    final expected = (rupeesPaid * 100).round();
    final raw = amount.round();
    if (raw <= 0) return expected;
    if (raw == expected) return raw;
    if (raw == rupeesPaid.round()) return expected;
    // Server may echo total payable (paise) while the rider chose a partial amount.
    if (raw > expected + 1) return expected;
    return expected;
  }
}

/// Gallery compress often writes JPEG bytes while keeping a .png/.webp name.
/// Live /api/upload rejects that mismatch ("File content does not match…").
class SniffedImage {
  const SniffedImage(this.extension, this.mediaType);
  final String extension;
  final MediaType mediaType;
}

SniffedImage sniffImageBytes(List<int> bytes) {
  if (bytes.length < 12) {
    throw ApiException('That photo is empty or damaged. Pick it again.');
  }
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
    return SniffedImage('jpg', MediaType('image', 'jpeg'));
  }
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return SniffedImage('png', MediaType('image', 'png'));
  }
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return SniffedImage('webp', MediaType('image', 'webp'));
  }
  throw ApiException(
    'Use a JPEG, PNG or WebP from Camera or Gallery. WhatsApp/HEIC files are not accepted.',
  );
}

double? _asDouble(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

class ApiListPage<T> {
  const ApiListPage({
    required this.items,
    required this.hasMore,
    required this.nextCursor,
  });

  final List<T> items;
  final bool hasMore;
  final String nextCursor;
}

class ApiException implements Exception {
  ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

class RideActionResult {
  const RideActionResult({
    required this.message,
    this.rideEndOtp = '',
    this.rideStatus = '',
  });

  final String message;
  final String rideEndOtp;
  final String rideStatus;
}

class BatteryEvidenceRecord {
  const BatteryEvidenceRecord({
    this.evidenceId = '',
    this.stage = '',
    this.batteryId = '',
    this.batteryPercentage = 0,
    this.odometerKm = 0,
    this.batteryPhotoUrl = '',
    this.meterPhotoUrl = '',
    this.capturedAt = '',
  });

  factory BatteryEvidenceRecord.fromJson(Map raw) => BatteryEvidenceRecord(
    evidenceId: (raw['evidenceId'] ?? raw['_id'] ?? '').toString(),
    stage: (raw['stage'] ?? '').toString(),
    batteryId: (raw['batteryId'] ?? '').toString(),
    batteryPercentage: _asDouble(raw['batteryPercentage']) ?? 0,
    odometerKm: _asDouble(raw['odometerKm']) ?? 0,
    batteryPhotoUrl: (raw['batteryPhotoUrl'] ?? '').toString(),
    meterPhotoUrl: (raw['meterPhotoUrl'] ?? '').toString(),
    capturedAt: (raw['capturedAt'] ?? '').toString(),
  );

  final String evidenceId;
  final String stage;
  final String batteryId;
  final double batteryPercentage;
  final double odometerKm;
  final String batteryPhotoUrl;
  final String meterPhotoUrl;
  final String capturedAt;
}

class BatterySwapSubmission {
  const BatterySwapSubmission({required this.used, required this.message});

  final int used;
  final String message;
}

class RiderLookup {
  const RiderLookup({
    required this.found,
    this.riderId,
    this.approvalStatus = '',
    this.bookingEnabled = false,
    this.fullName,
    this.email,
    this.profilePhotoUrl,
    this.instagramId,
    this.facebookId,
    this.message,
    this.walletAvailable = 0,
    this.walletStatus = '',
  });
  const RiderLookup.missing() : this(found: false);

  factory RiderLookup.fromData(Map d, {String? message}) {
    final status =
        (d['approvalStatus'] ??
                d['riderStatus'] ??
                d['status'] ??
                d['kycStatus'] ??
                d['riderApprovalStatus'] ??
                '')
            .toString();
    final enabled =
        d['bookingEnabled'] == true ||
        d['canBook'] == true ||
        d['bookingAllowed'] == true ||
        d['isApproved'] == true ||
        isApprovedStatus(status);
    return RiderLookup(
      found: true,
      riderId: (d['riderId'] ?? d['_id'] ?? d['id'])?.toString(),
      approvalStatus: status,
      bookingEnabled: enabled,
      fullName: (d['fullName'] ?? d['name'])?.toString(),
      email: d['email']?.toString(),
      profilePhotoUrl: (d['profilePhotoUrl'] ?? d['profilePhoto'])?.toString(),
      instagramId: d['instagramId']?.toString(),
      facebookId: d['facebookId']?.toString(),
      message: message,
      walletAvailable:
          _asDouble(d['walletAvailable'] ?? d['walletBalance']) ?? 0,
      walletStatus: d['walletStatus']?.toString() ?? '',
    );
  }

  static String _norm(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');

  static bool isApprovedStatus(String raw) {
    final t = _norm(raw);
    if (t.isEmpty) return false;
    if (t.contains('reject') || t.contains('block') || t.contains('suspend')) {
      return false;
    }
    return t == 'approved' ||
        t == 'active' ||
        t == 'verified' ||
        t == 'enabled' ||
        t.startsWith('approved');
  }

  static bool isRejectedStatus(String raw) {
    final t = _norm(raw);
    return t.contains('reject') || t.contains('block') || t == 'suspended';
  }

  static bool isPendingStatus(String raw) {
    final t = _norm(raw);
    if (t.isEmpty) return true;
    if (isApprovedStatus(raw) || isRejectedStatus(raw)) return false;
    return t.contains('review') ||
        t.contains('pending') ||
        t.contains('submit') ||
        t.contains('kyc') ||
        t.contains('wait');
  }

  final bool found;
  final String? riderId;
  final String approvalStatus;
  final bool bookingEnabled;
  final String? fullName;
  final String? email;
  final String? profilePhotoUrl;
  final String? instagramId;
  final String? facebookId;
  final String? message;
  final double walletAvailable;
  final String walletStatus;

  bool get walletBlocked => walletStatus.toLowerCase().contains('block');
}

class RegisterResult {
  RegisterResult({
    required this.ok,
    required this.statusCode,
    this.message,
    this.errors = const [],
    this.riderExists = false,
    this.riderId,
    this.riderStatus,
    this.bookingEnabled = false,
  });

  final bool ok;
  final int statusCode;
  final String? message;
  final List<String> errors;
  final bool riderExists;
  final String? riderId;
  final String? riderStatus;
  final bool bookingEnabled;
}
