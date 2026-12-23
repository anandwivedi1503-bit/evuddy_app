import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'api/evuddy_api.dart';
import 'state/registration_draft.dart';
import 'submitted_screen.dart';
import 'shell.dart';
import 'theme/evuddy.dart';
import 'rider_consent.dart';
import 'widgets/booking_ui.dart';
import 'widgets/chrome.dart';

class UploadDocumentsScreen extends StatefulWidget {
  const UploadDocumentsScreen({super.key});

  @override
  State<UploadDocumentsScreen> createState() => _UploadDocumentsScreenState();
}

class _UploadDocumentsScreenState extends State<UploadDocumentsScreen> {
  String? error;
  String? progress;
  bool busy = false;
  final _picker = ImagePicker();

  Future<void> _showConsentText(String title, String text) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _pick(void Function(String path) assign) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Add photo',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: Evuddy.ink,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(
                    Icons.photo_camera_outlined,
                    color: Evuddy.greenDeep,
                  ),
                  title: const Text('Camera'),
                  onTap: () => Navigator.pop(ctx, ImageSource.camera),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.photo_library_outlined,
                    color: Evuddy.greenDeep,
                  ),
                  title: const Text('Gallery'),
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (source == null || !mounted) return;
    final shot = await _picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 1600,
      requestFullMetadata: false,
    );
    if (shot == null) return;
    setState(() {
      assign(shot.path);
      error = null;
    });
  }

  Future<String> _up(
    String? path,
    String label,
    String filename, {
    String purpose = 'kyc-document',
  }) async {
    if (path == null) return '';
    setState(() => progress = 'Uploading $label…');
    final token = await _token();
    return EvuddyApi.uploadFile(
      file: File(path),
      idToken: token,
      filename: filename,
      purpose: purpose,
    );
  }

  Future<String> _token() async {
    final token = await registrationDraft.freshToken();
    if (token != null && token.isNotEmpty) return token;
    throw ApiException('Phone OTP expired. Go back and verify again.');
  }

  Future<void> _complete() async {
    final d = registrationDraft;
    if ((d.reference1DocumentPath != null || d.reference2DocumentPath != null) &&
        !d.referenceDataConsentAccepted) {
      setState(() => error = 'Confirm that your references agreed to share these documents for EVUDDY verification.');
      return;
    }
    if (d.aadhaarFrontPath == null ||
        d.aadhaarBackPath == null ||
        d.profilePhotoPath == null) {
      setState(
        () => error =
            'Aadhaar front, Aadhaar back and a profile photo are required.',
      );
      return;
    }
    if (d.aadhaarFrontPath == d.aadhaarBackPath) {
      setState(() => error = 'Aadhaar front and back cannot be the same file.');
      return;
    }
    if (!d.riderAgreementAccepted ||
        d.riderAgreementVersion != riderAgreementVersion ||
        !d.activeRideLocationConsentAccepted ||
        d.activeRideLocationConsentVersion !=
            activeRideLocationConsentVersion) {
      setState(
        () => error = 'Read and accept the rider agreement and active-ride location notice to continue.',
      );
      return;
    }
    setState(() {
      busy = true;
      error = null;
      progress = 'Preparing your registration…';
    });
    try {
      final front = await _up(
        d.aadhaarFrontPath,
        'Aadhaar front',
        'aadhaar-front',
      );
      final back = await _up(d.aadhaarBackPath, 'Aadhaar back', 'aadhaar-back');
      final lf = await _up(d.licenseFrontPath, 'licence front', 'dl-front');
      final lb = await _up(d.licenseBackPath, 'licence back', 'dl-back');
      final photo = await _up(
        d.profilePhotoPath,
        'profile photo',
        'profile',
        purpose: 'profile-photo',
      );
      final reference1Document = await _up(
        d.reference1DocumentPath,
        'Reference 1 document',
        'reference-1',
        purpose: 'reference-document',
      );
      final reference2Document = await _up(
        d.reference2DocumentPath,
        'Reference 2 document',
        'reference-2',
        purpose: 'reference-document',
      );
      setState(() => progress = 'Creating your rider account…');
      final token = await _token();
      final body = <String, dynamic>{
        'fullName': d.fullName,
        'phone': d.phone,
        'email': d.email,
        'phoneVerified': d.phoneVerified,
        'firebaseUid': d.firebaseUid,
        'firebaseIdToken': token,
        'aadhaarNumber': d.aadhaar,
        'drivingLicense': d.drivingLicense,
        'aadhaarFrontUrl': front,
        'aadhaarBackUrl': back,
        'profilePhotoUrl': photo,
        'instagramId': d.instagramId,
        'facebookId': d.facebookId,
        'comingThrough': d.comingThrough,
        if (d.referralCode.trim().isNotEmpty)
          'referralCode': d.referralCode.trim().toUpperCase(),
        'pickupCityAck': d.pickupCityAck,
        'riderAgreementAccepted': true,
        'activeRideLocationConsentAccepted': true,
        'reference1Name': d.reference1Name,
        'reference1Phone': d.reference1Phone,
        'reference1Address': d.reference1Address,
        if (reference1Document.isNotEmpty)
          'reference1DocumentPublicId': reference1Document,
        'reference2Name': d.reference2Name,
        'reference2Phone': d.reference2Phone,
        'reference2Address': d.reference2Address,
        if (reference2Document.isNotEmpty)
          'reference2DocumentPublicId': reference2Document,
        'currentAddress': d.currentAddress,
        'referenceDataConsentAccepted': d.referenceDataConsentAccepted,
      };
      if (lf.isNotEmpty) body['licenseFrontUrl'] = lf;
      if (lb.isNotEmpty) body['licenseBackUrl'] = lb;
      final result = await EvuddyApi.createRider(body);
      if (!mounted) return;
      if (result.riderExists &&
          RiderLookup.isRejectedStatus(result.riderStatus ?? '')) {
        setState(() {
          busy = false;
          progress = null;
          error = result.message ?? 'This registration was rejected.';
        });
        return;
      }
      if (!result.ok && !result.riderExists) {
        setState(() {
          busy = false;
          progress = null;
          error = result.message ?? 'Could not create the rider.';
        });
        return;
      }
      d
        ..riderId = result.riderId
        ..approvalStatus =
            result.riderStatus ??
            (result.ok ? 'Under Review' : d.approvalStatus)
        ..bookingEnabled = result.bookingEnabled
        ..riderAgreementVersion = riderAgreementVersion
        ..activeRideLocationConsentVersion = activeRideLocationConsentVersion;
      if (photo.isNotEmpty) {
        d.profilePhotoUrl = photo;
      }
      await d.persist();
      if (!mounted) return;
      if (d.canBook) {
        d.jumpToTab(1);
        Navigator.of(context).pushAndRemoveUntil(
          evuddyRoute(const RiderShell(startIndex: 1)),
          (route) => false,
        );
        return;
      }
      Navigator.pushReplacement(context, evuddyRoute(const SubmittedScreen()));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        busy = false;
        progress = null;
        error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = registrationDraft;
    return BookStage(
      kicker: 'Documents',
      title: 'Clear photos, faster approval',
      subtitle: 'Upload both Aadhaar sides and your photo. Helpdesk compares your typed name and Aadhaar number with the documents before approval.',
      step: 4,
      error: error,
      footer: EvuddyButton(
        sun: true,
        label: busy ? (progress ?? 'Working…') : 'Complete registration',
        busy: busy,
        onPressed: busy ? null : _complete,
      ),
      children: [
        if (progress != null && busy) InfoNote(text: progress!),
        if (progress != null && busy) const SizedBox(height: 12),
        DocTile(
          title: 'Aadhaar card — front',
          subtitle: 'Required',
          icon: Icons.badge_outlined,
          selected: d.aadhaarFront,
          onTap: () => _pick((p) => d.aadhaarFrontPath = p),
        ),
        DocTile(
          title: 'Aadhaar card — back',
          subtitle: 'Required',
          icon: Icons.badge_outlined,
          selected: d.aadhaarBack,
          onTap: () => _pick((p) => d.aadhaarBackPath = p),
        ),
        DocTile(
          title: 'Driving licence — front',
          subtitle: 'Optional',
          icon: Icons.directions_car_outlined,
          selected: d.licenseFront,
          onTap: () => _pick((p) => d.licenseFrontPath = p),
        ),
        DocTile(
          title: 'Driving licence — back',
          subtitle: 'Optional',
          icon: Icons.directions_car_outlined,
          selected: d.licenseBack,
          onTap: () => _pick((p) => d.licenseBackPath = p),
        ),
        DocTile(
          title: 'Profile photo',
          subtitle: 'Required · face clearly visible',
          icon: Icons.person_outline_rounded,
          selected: d.profilePhoto,
          onTap: () => _pick((p) => d.profilePhotoPath = p),
        ),
        const SizedBox(height: 12),
        TextFormField(
          initialValue: d.referralCode,
          textCapitalization: TextCapitalization.characters,
          maxLength: 16,
          decoration: const InputDecoration(
            labelText: 'Rider referral code (optional)',
            hintText: 'Enter the code shared by an EVUDDY rider',
            helperText: 'Referral rewards require approved KYC and seven paid ride days.',
            border: OutlineInputBorder(),
          ),
          onChanged: (value) {
            d.referralCode = value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
            unawaited(d.persist());
          },
        ),
        const SizedBox(height: 8),
        const InfoNote(text: 'Reference documents are optional. Reference images are stored as authenticated files and are visible only through the authorized KYC dashboard.'),
        const SizedBox(height: 8),
        DocTile(
          title: 'Reference 1 document',
          subtitle: 'Optional · image of a reference document',
          icon: Icons.folder_shared_outlined,
          selected: d.reference1DocumentPath == null
              ? ''
              : File(d.reference1DocumentPath!).uri.pathSegments.last,
          onTap: () => _pick((p) => d.reference1DocumentPath = p),
        ),
        DocTile(
          title: 'Reference 2 document',
          subtitle: 'Optional · image of a reference document',
          icon: Icons.folder_shared_outlined,
          selected: d.reference2DocumentPath == null
              ? ''
              : File(d.reference2DocumentPath!).uri.pathSegments.last,
          onTap: () => _pick((p) => d.reference2DocumentPath = p),
        ),
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFFFFF8E7),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Rider responsibility agreement'),
                  subtitle: const Text(
                    'Use the scooter lawfully, take reasonable care, and report loss or damage promptly.',
                  ),
                  trailing: TextButton(
                    onPressed: () => _showConsentText(
                      'Rider responsibility agreement',
                      riderAgreementText,
                    ),
                    child: const Text('Read'),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value:
                      d.riderAgreementAccepted &&
                      d.riderAgreementVersion == riderAgreementVersion,
                  title: const Text('I have read and accept this agreement.'),
                  onChanged: busy
                      ? null
                      : (value) {
                          setState(() {
                            d.riderAgreementAccepted = value == true;
                            d.riderAgreementVersion = value == true
                                ? riderAgreementVersion
                                : '';
                          });
                          unawaited(d.persist());
                        },
                ),
              ],
            ),
          ),
        ),
        Card(
          color: const Color(0xFFEAF6FF),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active-ride location sharing'),
                  subtitle: const Text(
                    'Phone GPS is shared with authorized EVUDDY operations only while a rental ride is active.',
                  ),
                  trailing: TextButton(
                    onPressed: () => _showConsentText(
                      'Active-ride location sharing notice',
                      activeRideLocationConsentText,
                    ),
                    child: const Text('Read'),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value:
                      d.activeRideLocationConsentAccepted &&
                      d.activeRideLocationConsentVersion ==
                          activeRideLocationConsentVersion,
                  title: const Text(
                    'I understand and consent to this active-ride location sharing.',
                  ),
                  onChanged: busy
                      ? null
                      : (value) {
                          setState(() {
                            d.activeRideLocationConsentAccepted = value == true;
                            d.activeRideLocationConsentVersion = value == true
                                ? activeRideLocationConsentVersion
                                : '';
                          });
                          unawaited(d.persist());
                        },
                ),
                const Text(
                  'The app asks for device location permission before the ride starts. Sharing ends when the ride ends; scooter IoT tracking is separate.',
                  style: TextStyle(fontSize: 12, height: 1.4),
                ),
                const SizedBox(height: 8),
                const Text(
                  'The rider agreement is a draft and should be reviewed by EVUDDY’s Indian counsel before being treated as a final contract.',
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
      ],
    );
  }
}
