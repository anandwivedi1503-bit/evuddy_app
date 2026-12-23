import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/rider_gps_sync.dart';
import '../services/rider_session_cleanup.dart';
import '../services/trip_countdown_sync.dart';
import '../api/evuddy_api.dart';
import '../api/firebase_phone.dart';

class RegistrationDraft {
  String phone = '';
  bool phoneVerified = false;
  String? firebaseUid;
  String? firebaseIdToken;
  String? firebaseRefreshToken;
  String? verificationId;

  String fullName = '';
  String email = '';
  String comingThrough = 'Direct / Evuddy';
  String referralCode = '';
  bool riderAgreementAccepted = false;
  bool activeRideLocationConsentAccepted = false;
  String riderAgreementVersion = '';
  String activeRideLocationConsentVersion = '';
  String pickupCityAck = '';

  String aadhaar = '';
  String drivingLicense = '';
  String instagramId = '';
  String facebookId = '';
  String currentAddress = '';
  String reference1Name = '';
  String reference1Phone = '';
  String reference1Address = '';
  String reference2Name = '';
  String reference2Phone = '';
  String reference2Address = '';
  bool referenceDataConsentAccepted = false;

  String? aadhaarFrontPath;
  String? aadhaarBackPath;
  String? licenseFrontPath;
  String? licenseBackPath;
  String? profilePhotoPath;
  String? reference1DocumentPath;
  String? reference2DocumentPath;
  String profilePhotoUrl = '';

  String? riderId;
  String approvalStatus = '';
  bool bookingEnabled = false;
  bool apiOnline = false;
  String? chosenPlan;
  String? chosenCity;
  String? chosenHubId;
  String? chosenDuration;
  String? rentalPlanId;
  int rentalUnits = 1;
  RiderBooking? activeBooking;
  String otpGate = 'register'; // register | book
  int shellTab = 0;
  int? _tabJump;
  bool dismissedCompleted = false;
  double depositHeld = 0;
  String depositStatus = 'none'; // none | held | refund_pending | released
  String? depositBookingId;
  double walletAvailable = 0;
  String walletStatus = '';

  String get depositLabel {
    switch (depositStatus) {
      case 'held':
        return 'Held · Rent to Own';
      case 'refund_pending':
        return 'Scooter back · refund queued';
      case 'released':
        return 'Released';
      default:
        return 'No hold';
    }
  }

  bool get isApproved =>
      bookingEnabled || RiderLookup.isApprovedStatus(approvalStatus);

  bool get isRejected => RiderLookup.isRejectedStatus(approvalStatus);

  bool get isPendingKyc =>
      phoneVerified &&
      !isApproved &&
      !isRejected &&
      riderId != null &&
      riderId!.isNotEmpty;

  bool get canBook => phoneVerified && isApproved;

  double get currentDepositAmount {
    if (depositHeld > 0.009) return depositHeld;
    final bookingDeposit = activeBooking?.securityDepositHeld ?? 0;
    if (bookingDeposit > 0.009) return bookingDeposit;
    return 0;
  }

  String rtoNomineeName = '';
  String rtoNomineeRelation = 'Father';
  String rtoGuardianName = '';
  String rtoEmergencyPhone = '';
  String rtoAddress = '';
  String rtoOccupation = '';
  bool rtoAgreed = false;

  RtoAgreement get rtoAgreement => RtoAgreement(
    nomineeName: rtoNomineeName,
    nomineeRelation: rtoNomineeRelation,
    guardianName: rtoGuardianName,
    emergencyPhone: rtoEmergencyPhone,
    email: email,
    address: rtoAddress,
    occupation: rtoOccupation,
    agreed: rtoAgreed,
  );

  bool get hasPersonalProfile {
    final n = fullName.trim().replaceAll(RegExp(r'\s+'), ' ');
    final e = email.trim().toLowerCase();
    return RtoAgreement.namePattern.hasMatch(n) &&
        RtoAgreement.emailPattern.hasMatch(e);
  }

  /// Phone-first Book EV always collects name + email after OTP.
  /// Home Register already collected them, so OTP continues to KYC.
  bool get shouldCollectPersonalAfterOtp =>
      otpGate != 'register' || !hasPersonalProfile;

  void resetProfileForNewPhone() {
    fullName = '';
    email = '';
    comingThrough = 'Direct / Evuddy';
    referralCode = '';
    riderAgreementAccepted = false;
    activeRideLocationConsentAccepted = false;
    riderAgreementVersion = '';
    activeRideLocationConsentVersion = '';
    pickupCityAck = '';
    aadhaar = '';
    drivingLicense = '';
    instagramId = '';
    facebookId = '';
    currentAddress = '';
    reference1Name = '';
    reference1Phone = '';
    reference1Address = '';
    reference2Name = '';
    reference2Phone = '';
    reference2Address = '';
    referenceDataConsentAccepted = false;
    aadhaarFrontPath = null;
    aadhaarBackPath = null;
    licenseFrontPath = null;
    licenseBackPath = null;
    profilePhotoPath = null;
    reference1DocumentPath = null;
    reference2DocumentPath = null;
    riderId = null;
    approvalStatus = '';
    bookingEnabled = false;
    activeBooking = null;
  }

  /// Website `/api/bookings/mine` — skip plan pick while this booking is live.
  bool get hasLiveBooking {
    final b = activeBooking;
    if (b == null || b.bookingId.isEmpty) return false;
    if (b.completed || b.cancelled) return false;
    if (b.inRide || b.readyForPickup || b.pickupOtpVerified) {
      return true;
    }
    if (b.hasPickupOtp && !b.completed && !b.cancelled) {
      return true;
    }
    final pay = b.paymentStatus.toLowerCase();
    if (pay == 'pending' || pay == 'partial' || pay.contains('pending')) {
      return true;
    }
    return false;
  }

  /// Keep the thank-you workspace until the rider starts a new Normal / RTO booking.
  bool get showRideWorkspace {
    if (hasLiveBooking) return true;
    final b = activeBooking;
    return b != null && b.completed && !dismissedCompleted;
  }

  /// After a closed ride, return to Normal / Rent to Own instead of the last page.
  Future<void> startFreshBooking() async {
    dismissedCompleted = true;
    activeBooking = null;
    chosenPlan = null;
    chosenDuration = null;
    rentalPlanId = null;
    await persist();
    riderSessionTick.value++;
  }

  void applyActiveBooking(RiderBooking? mine) {
    if (mine != null &&
        (mine.completed || mine.cancelled) &&
        dismissedCompleted) {
      activeBooking = null;
      persist();
      riderSessionTick.value++;
      return;
    }
    activeBooking = mine;
    if (mine == null || mine.bookingId.isEmpty) {
      persist();
      riderSessionTick.value++;
      return;
    }
    if (!mine.completed && !mine.cancelled) {
      dismissedCompleted = false;
    } else {
      persist();
      riderSessionTick.value++;
      return;
    }
    if (mine.isRentToOwn) {
      chosenPlan = 'rto';
      chosenDuration = 'Rent To Own';
    } else {
      chosenPlan = 'rental';
      if (mine.rentalPlanId.isNotEmpty &&
          CatalogRates.rentalTier(mine.rentalPlanId) != null) {
        rentalPlanId = mine.rentalPlanId;
      }
      const modes = ['Hourly', 'Daily', 'Weekly', 'Monthly'];
      if (modes.contains(mine.rentalMode)) {
        chosenDuration = mine.rentalMode;
      } else {
        chosenDuration ??= 'Daily';
      }
    }
    if (mine.city.isNotEmpty) chosenCity = mine.city;
    TripCountdownSync.apply(mine);
    RiderGpsSync.schedule(mine);
    persist();
    riderSessionTick.value++;
  }

  bool get aadhaarFront => aadhaarFrontPath != null;
  bool get aadhaarBack => aadhaarBackPath != null;
  bool get licenseFront => licenseFrontPath != null;
  bool get licenseBack => licenseBackPath != null;
  bool get profilePhoto => profilePhotoPath != null;

  String get phoneDisplay {
    if (phone.length != 10) return phone;
    return '+91 ${phone.substring(0, 5)} ${phone.substring(5)}';
  }

  void applyLookup(RiderLookup lookup) {
    if (!lookup.found) return;
    if (lookup.riderId != null && lookup.riderId!.isNotEmpty) {
      riderId = lookup.riderId;
    }
    if (lookup.fullName != null && lookup.fullName!.isNotEmpty) {
      fullName = lookup.fullName!;
    }
    if (lookup.email != null && lookup.email!.isNotEmpty) {
      email = lookup.email!;
    }
    if (lookup.profilePhotoUrl != null && lookup.profilePhotoUrl!.isNotEmpty) {
      profilePhotoUrl = lookup.profilePhotoUrl!;
    }
    if (lookup.instagramId != null) instagramId = lookup.instagramId!;
    if (lookup.facebookId != null) facebookId = lookup.facebookId!;
    approvalStatus = lookup.approvalStatus;
    bookingEnabled =
        lookup.bookingEnabled ||
        RiderLookup.isApprovedStatus(lookup.approvalStatus);
    walletAvailable = lookup.walletAvailable;
    walletStatus = lookup.walletStatus;
    persist();
    riderSessionTick.value++;
  }

  void jumpToTab(int i) {
    shellTab = i;
    _tabJump = i;
    riderSessionTick.value++;
  }

  int? takeTabJump() {
    final t = _tabJump;
    _tabJump = null;
    return t;
  }

  Future<String?> freshToken({bool force = false}) async {
    final token = await EvuddyFirebase.freshIdToken(
      storedToken: firebaseIdToken,
      refreshToken: firebaseRefreshToken,
      expectedUid: firebaseUid,
      force: force,
    );
    if (token != null &&
        token.isNotEmpty &&
        !EvuddyFirebase.jwtExpired(token)) {
      firebaseIdToken = token;
      final nextRefresh = EvuddyFirebase.lastRefreshToken;
      if (nextRefresh != null && nextRefresh.isNotEmpty) {
        firebaseRefreshToken = nextRefresh;
      }
      persist();
      return token;
    }
    return null;
  }

  bool isAuthError(Object e) {
    final m = e.toString().toLowerCase();
    return m.contains('sign in again') ||
        m.contains('sign in required') ||
        m.contains('registered mobile') ||
        m.contains('unauthorized') ||
        m.contains('id token verification');
  }

  Future<void> logout() async {
    final notifyBookingId = activeBooking?.bookingId;
    try {
      await EvuddyFirebase.ensure();
      await EvuddyFirebase.signOut();
    } catch (_) {}
    await clearRiderLocalTripState(bookingIdForNotifications: notifyBookingId);
    activeBooking = null;
    await clearSession();
  }

  Future<RiderLookup?> refreshFromServer({bool forceToken = false}) async {
    if (phone.length != 10) return null;
    final token = await freshToken(force: forceToken);
    if (token == null || token.isEmpty) return null;
    try {
      var lookup = await EvuddyApi.lookupRider(phone: phone, idToken: token);
      if (!lookup.found) {
        final retryToken = await freshToken(force: true);
        if (retryToken != null &&
            retryToken.isNotEmpty &&
            retryToken != token) {
          lookup = await EvuddyApi.lookupRider(
            phone: phone,
            idToken: retryToken,
          );
        }
      }
      if (lookup.found) applyLookup(lookup);
      try {
        applyActiveBooking(await EvuddyApi.myBooking(token));
      } catch (_) {}
      RiderGpsSync.schedule(activeBooking);
      persist();
      return lookup;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSession() async {
    phone = '';
    phoneVerified = false;
    firebaseIdToken = null;
    firebaseRefreshToken = null;
    firebaseUid = null;
    verificationId = null;
    resetProfileForNewPhone();
    chosenPlan = null;
    chosenDuration = null;
    rentalPlanId = null;
    chosenCity = null;
    chosenHubId = null;
    otpGate = 'register';
    depositHeld = 0;
    depositStatus = 'none';
    depositBookingId = null;
    walletAvailable = 0;
    walletStatus = '';
    rtoNomineeName = '';
    rtoNomineeRelation = 'Father';
    rtoGuardianName = '';
    rtoEmergencyPhone = '';
    rtoAddress = '';
    rtoOccupation = '';
    rtoAgreed = false;
    dismissedCompleted = false;
    activeBooking = null;
    await persist();
    riderSessionTick.value++;
  }

  Future<void> restore() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      phone = m['phone']?.toString() ?? phone;
      phoneVerified = m['phoneVerified'] == true;
      firebaseUid = m['firebaseUid']?.toString();
      firebaseIdToken = m['firebaseIdToken']?.toString();
      firebaseRefreshToken = m['firebaseRefreshToken']?.toString();
      fullName = m['fullName']?.toString() ?? fullName;
      email = m['email']?.toString() ?? email;
      profilePhotoUrl = m['profilePhotoUrl']?.toString() ?? profilePhotoUrl;
      final path = m['profilePhotoPath']?.toString();
      if (path != null && path.isNotEmpty) profilePhotoPath = path;
      instagramId = m['instagramId']?.toString() ?? instagramId;
      facebookId = m['facebookId']?.toString() ?? facebookId;
      currentAddress = m['currentAddress']?.toString() ?? currentAddress;
      reference1Name = m['reference1Name']?.toString() ?? reference1Name;
      reference1Phone = m['reference1Phone']?.toString() ?? reference1Phone;
      reference1Address = m['reference1Address']?.toString() ?? reference1Address;
      reference2Name = m['reference2Name']?.toString() ?? reference2Name;
      reference2Phone = m['reference2Phone']?.toString() ?? reference2Phone;
      reference2Address = m['reference2Address']?.toString() ?? reference2Address;
      referenceDataConsentAccepted = m['referenceDataConsentAccepted'] == true;
      reference1DocumentPath = m['reference1DocumentPath']?.toString();
      reference2DocumentPath = m['reference2DocumentPath']?.toString();
      comingThrough = m['comingThrough']?.toString() ?? comingThrough;
      referralCode = m['referralCode']?.toString() ?? referralCode;
      riderAgreementAccepted = m['riderAgreementAccepted'] == true;
      activeRideLocationConsentAccepted =
          m['activeRideLocationConsentAccepted'] == true;
      riderAgreementVersion = m['riderAgreementVersion']?.toString() ?? '';
      activeRideLocationConsentVersion =
          m['activeRideLocationConsentVersion']?.toString() ?? '';
      pickupCityAck = m['pickupCityAck']?.toString() ?? pickupCityAck;
      riderId = m['riderId']?.toString();
      approvalStatus = m['approvalStatus']?.toString() ?? approvalStatus;
      bookingEnabled = m['bookingEnabled'] == true;
      chosenCity = m['chosenCity']?.toString();
      chosenHubId = m['chosenHubId']?.toString();
      chosenPlan = m['chosenPlan']?.toString();
      chosenDuration = m['chosenDuration']?.toString();
      rentalPlanId = m['rentalPlanId']?.toString();
      rentalUnits = m['rentalUnits'] is int
          ? m['rentalUnits'] as int
          : int.tryParse(m['rentalUnits']?.toString() ?? '') ?? rentalUnits;
      rtoNomineeName = m['rtoNomineeName']?.toString() ?? rtoNomineeName;
      rtoNomineeRelation =
          m['rtoNomineeRelation']?.toString() ?? rtoNomineeRelation;
      rtoGuardianName = m['rtoGuardianName']?.toString() ?? rtoGuardianName;
      rtoEmergencyPhone =
          m['rtoEmergencyPhone']?.toString() ?? rtoEmergencyPhone;
      rtoAddress = m['rtoAddress']?.toString() ?? rtoAddress;
      rtoOccupation = m['rtoOccupation']?.toString() ?? rtoOccupation;
      rtoAgreed = m['rtoAgreed'] == true;
      dismissedCompleted = m['dismissedCompleted'] == true;
      depositHeld = (m['depositHeld'] is num)
          ? (m['depositHeld'] as num).toDouble()
          : depositHeld;
      depositStatus = m['depositStatus']?.toString() ?? depositStatus;
      depositBookingId = m['depositBookingId']?.toString();
      walletAvailable = (m['walletAvailable'] is num)
          ? (m['walletAvailable'] as num).toDouble()
          : walletAvailable;
      walletStatus = m['walletStatus']?.toString() ?? walletStatus;
      final rawBooking = m['activeBooking'];
      if (phoneVerified && rawBooking is Map) {
        activeBooking = RiderBooking.fromJson(rawBooking);
        if (activeBooking!.isRentToOwn) {
          chosenPlan = 'rto';
          chosenDuration = 'Rent To Own';
        } else if (activeBooking!.rentalMode.isNotEmpty) {
          chosenPlan = 'rental';
          if (activeBooking!.rentalPlanId.isNotEmpty &&
              CatalogRates.rentalTier(activeBooking!.rentalPlanId) != null) {
            rentalPlanId = activeBooking!.rentalPlanId;
          }
        }
        TripCountdownSync.apply(activeBooking);
      } else {
        activeBooking = null;
      }
    } catch (_) {}
  }

  Future<void> persist() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _prefsKey,
        jsonEncode({
          'phone': phone,
          'phoneVerified': phoneVerified,
          'firebaseUid': firebaseUid,
          'firebaseIdToken': firebaseIdToken,
          'firebaseRefreshToken': firebaseRefreshToken,
          'fullName': fullName,
          'email': email,
          'profilePhotoUrl': profilePhotoUrl,
          if (profilePhotoPath != null) 'profilePhotoPath': profilePhotoPath,
          'instagramId': instagramId,
          'facebookId': facebookId,
          'currentAddress': currentAddress,
          'reference1Name': reference1Name,
          'reference1Phone': reference1Phone,
          'reference1Address': reference1Address,
          'reference2Name': reference2Name,
          'reference2Phone': reference2Phone,
          'reference2Address': reference2Address,
          'referenceDataConsentAccepted': referenceDataConsentAccepted,
          if (reference1DocumentPath != null) 'reference1DocumentPath': reference1DocumentPath,
          if (reference2DocumentPath != null) 'reference2DocumentPath': reference2DocumentPath,
          'comingThrough': comingThrough,
          'referralCode': referralCode,
          'riderAgreementAccepted': riderAgreementAccepted,
          'activeRideLocationConsentAccepted':
              activeRideLocationConsentAccepted,
          'riderAgreementVersion': riderAgreementVersion,
          'activeRideLocationConsentVersion': activeRideLocationConsentVersion,
          'pickupCityAck': pickupCityAck,
          'riderId': riderId,
          'approvalStatus': approvalStatus,
          'bookingEnabled': bookingEnabled,
          'chosenCity': chosenCity,
          'chosenHubId': chosenHubId,
          'chosenPlan': chosenPlan,
          'chosenDuration': chosenDuration,
          'rentalPlanId': rentalPlanId,
          'rentalUnits': rentalUnits,
          'rtoNomineeName': rtoNomineeName,
          'rtoNomineeRelation': rtoNomineeRelation,
          'rtoGuardianName': rtoGuardianName,
          'rtoEmergencyPhone': rtoEmergencyPhone,
          'rtoAddress': rtoAddress,
          'rtoOccupation': rtoOccupation,
          'rtoAgreed': rtoAgreed,
          'dismissedCompleted': dismissedCompleted,
          'depositHeld': depositHeld,
          'depositStatus': depositStatus,
          'depositBookingId': depositBookingId,
          'walletAvailable': walletAvailable,
          'walletStatus': walletStatus,
          if (activeBooking != null) 'activeBooking': activeBooking!.toJson(),
        }),
      );
    } catch (_) {}
  }
}

const _prefsKey = 'evuddy_rider_session_v1';

final registrationDraft = RegistrationDraft();
final riderSessionTick = ValueNotifier(0);
