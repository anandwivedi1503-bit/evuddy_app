import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'api/evuddy_api.dart';

class BatteryEvidenceCaptureScreen extends StatefulWidget {
  const BatteryEvidenceCaptureScreen({
    super.key,
    required this.idToken,
    required this.bookingId,
    required this.stage,
  });

  final String idToken;
  final String bookingId;
  final String stage;

  @override
  State<BatteryEvidenceCaptureScreen> createState() =>
      _BatteryEvidenceCaptureScreenState();
}

class _BatteryEvidenceCaptureScreenState
    extends State<BatteryEvidenceCaptureScreen> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();
  final _batteryPercent = TextEditingController();
  final _odometer = TextEditingController();
  final _batteryId = TextEditingController();
  File? _batteryPhoto;
  File? _meterPhoto;
  bool _saving = false;
  String? _error;
  int _step = 0;

  bool get _isStart => widget.stage == 'RIDE_START';

  @override
  void dispose() {
    _batteryPercent.dispose();
    _odometer.dispose();
    _batteryId.dispose();
    super.dispose();
  }

  Future<File?> _capturePhoto(String label) async {
    try {
      final image = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 82,
        maxWidth: 1800,
        maxHeight: 1800,
      );
      if (image == null) return null;
      return File(image.path);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error =
              'Could not open the camera for $label. Check camera access and try again.';
        });
      }
      return null;
    }
  }

  Future<void> _captureBattery() async {
    final image = await _capturePhoto('the battery');
    if (!mounted || image == null) return;
    setState(() {
      _batteryPhoto = image;
      _error = null;
    });
  }

  Future<void> _captureMeter() async {
    final image = await _capturePhoto('the scooter meter');
    if (!mounted || image == null) return;
    setState(() {
      _meterPhoto = image;
      _error = null;
    });
  }

  double? _readNumber(TextEditingController controller) {
    final value = double.tryParse(controller.text.trim());
    return value != null && value.isFinite ? value : null;
  }

  void _next() {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if ((_step == 0 && _batteryPhoto == null) || (_step == 1 && _meterPhoto == null)) {
      setState(() => _error = 'Capture the photo for this step before continuing.');
      return;
    }
    setState(() { _step += 1; _error = null; });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_batteryPhoto == null || _meterPhoto == null) {
      setState(
        () => _error =
            'Capture both the battery label and the scooter meter to continue.',
      );
      return;
    }
    final percentage = _readNumber(_batteryPercent)!;
    final odometer = _readNumber(_odometer)!;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await EvuddyApi.submitBatteryEvidence(
        idToken: widget.idToken,
        bookingId: widget.bookingId,
        stage: widget.stage,
        batteryPhoto: _batteryPhoto!,
        meterPhoto: _meterPhoto!,
        batteryPercentage: percentage,
        odometerKm: odometer,
        batteryId: _batteryId.text,
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = _isStart
        ? 'Starting battery check'
        : 'Final yard-return check';
    final hint = _isStart
        ? 'The ride has started. Photograph the fitted battery and meter before riding or recording a swap.'
        : 'The yard has accepted the return OTP. Photograph the returned battery and meter now to close the evidence record.';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
            children: [
              _EvidenceIntro(
                icon: _isStart
                    ? Icons.electric_bolt_rounded
                    : Icons.assignment_turned_in_rounded,
                title: title,
                body: hint,
                bookingId: widget.bookingId,
              ),
              const SizedBox(height: 18),
              Text('Step ${_step + 1} of 3 · ${['Battery', 'Scooter meter', 'Review'][_step]}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (_step == 0) ...[
              _CameraPhotoCard(
                label: 'Battery label photo',
                helper: 'Keep the pack ID and visible charge label clear.',
                image: _batteryPhoto,
                onCapture: _captureBattery,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _batteryPercent,
                label: 'Battery percentage',
                hint: 'For example, 92',
                suffix: '%',
                validator: (value) {
                  final number = double.tryParse(value?.trim() ?? '');
                  if (number == null ||
                      !number.isFinite ||
                      number < 0 ||
                      number > 100) {
                    return 'Enter a value from 0 to 100.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _batteryId,
                label: 'BatterySmart pack ID',
                hint: 'Enter the ID printed on the pack, if visible',
                optional: true,
                maxLength: 80,
              ),
              ],
              if (_step == 1) ...[
                _CameraPhotoCard(
                  label: 'Scooter meter photo',
                  helper: 'Show the battery reading and odometer on the display.',
                  image: _meterPhoto,
                  onCapture: _captureMeter,
                ),
                const SizedBox(height: 12),
                _EvidenceField(
                  controller: _odometer,
                  label: 'Odometer reading',
                  hint: 'Read the scooter display',
                  suffix: 'km',
                  validator: (value) {
                    final number = double.tryParse(value?.trim() ?? '');
                    if (number == null || !number.isFinite || number < 0 || number > 2000000) {
                      return 'Enter the odometer reading in kilometres.';
                    }
                    return null;
                  },
                ),
              ],
              if (_step == 2)
                Text('Battery: ${_batteryPercent.text}% ${_batteryId.text}\nMeter: ${_odometer.text} km\nBoth photos are ready to save.',
                  style: const TextStyle(height: 1.5)),
              if (_error != null) ...[
                const SizedBox(height: 14),
                _ErrorBanner(message: _error!),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : (_step < 2 ? _next : _save),
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_upload_outlined),
                label: Text(
                  _saving ? 'Saving…' : _step < 2 ? 'Next' : 'Save battery evidence',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                  backgroundColor: const Color(0xFF111827),
                  foregroundColor: Colors.white,
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              if (_step > 0)
                TextButton(onPressed: _saving ? null : () => setState(() { _step -= 1; _error = null; }),
                  child: const Text('Back')),
              const SizedBox(height: 10),
              const Text(
                'Photos and readings are saved to this booking and shown to authorized EVUDDY operations staff.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class BatterySwapCaptureScreen extends StatefulWidget {
  const BatterySwapCaptureScreen({
    super.key,
    required this.idToken,
    required this.bookingId,
    required this.planName,
    required this.used,
    required this.included,
    required this.unlimited,
    required this.payPerUse,
  });

  final String idToken;
  final String bookingId;
  final String planName;
  final int used;
  final int included;
  final bool unlimited;
  final bool payPerUse;

  @override
  State<BatterySwapCaptureScreen> createState() =>
      _BatterySwapCaptureScreenState();
}

class _BatterySwapCaptureScreenState extends State<BatterySwapCaptureScreen> {
  late final String _swapId = 'RIDER-${widget.bookingId}-${DateTime.now().microsecondsSinceEpoch}';
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();
  final _station = TextEditingController();
  final _outId = TextEditingController();
  final _inId = TextEditingController();
  final _outPercent = TextEditingController();
  final _inPercent = TextEditingController();
  final _odometer = TextEditingController();
  File? _outPhoto;
  File? _inPhoto;
  File? _meterPhoto;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _station.dispose();
    _outId.dispose();
    _inId.dispose();
    _outPercent.dispose();
    _inPercent.dispose();
    _odometer.dispose();
    super.dispose();
  }

  Future<File?> _capturePhoto(String label) async {
    try {
      final image = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 82,
        maxWidth: 1800,
        maxHeight: 1800,
      );
      return image == null ? null : File(image.path);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not open the camera for $label. Check camera access and try again.',
        );
      }
      return null;
    }
  }

  Future<void> _capture(String photo, String label) async {
    final image = await _capturePhoto(label);
    if (!mounted || image == null) return;
    setState(() {
      switch (photo) {
        case 'out':
          _outPhoto = image;
          break;
        case 'in':
          _inPhoto = image;
          break;
        default:
          _meterPhoto = image;
          break;
      }
      _error = null;
    });
  }

  double? _read(TextEditingController controller) {
    final value = double.tryParse(controller.text.trim());
    return value != null && value.isFinite ? value : null;
  }

  String? _percentageValidator(String? value) {
    final amount = double.tryParse(value?.trim() ?? '');
    if (amount == null || !amount.isFinite || amount < 0 || amount > 100) {
      return 'Enter a value from 0 to 100.';
    }
    return null;
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_outPhoto == null || _inPhoto == null || _meterPhoto == null) {
      setState(
        () => _error = 'Capture the old pack, replacement pack, and scooter meter before saving.',
      );
      return;
    }
    final outId = _outId.text.trim();
    final inId = _inId.text.trim();
    if (outId.isEmpty ||
        inId.isEmpty ||
        outId.toUpperCase() == inId.toUpperCase()) {
      setState(
        () => _error = 'Enter different pack IDs for the removed and replacement batteries.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await EvuddyApi.submitRiderBatterySwap(
        idToken: widget.idToken,
        bookingId: widget.bookingId,
        swapId: _swapId,
        batteryOutId: outId,
        batteryInId: inId,
        batteryOutPercentage: _read(_outPercent)!,
        batteryInPercentage: _read(_inPercent)!,
        odometerKm: _read(_odometer)!,
        batteryOutPhoto: _outPhoto!,
        batteryInPhoto: _inPhoto!,
        meterPhoto: _meterPhoto!,
        stationName: _station.text,
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final planMessage = widget.unlimited
        ? '${widget.planName} includes unlimited swaps. This visit will be logged.'
        : widget.payPerUse
        ? '${widget.planName} is pay-per-swap. This records the visit; any charge is reviewed separately.'
        : '${widget.planName}: ${widget.used} of ${widget.included} included swaps used.';
    return Scaffold(
      appBar: AppBar(title: const Text('Battery swap evidence')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
            children: [
              _EvidenceIntro(
                icon: Icons.battery_charging_full_rounded,
                title: 'Record this station visit',
                body:
                    '$planMessage Photograph the removed battery, replacement battery, and meter. Each visit is counted separately.',
                bookingId: widget.bookingId,
              ),
              const SizedBox(height: 18),
              _CameraPhotoCard(
                label: 'Removed battery',
                helper: 'Photograph the old pack and its charge label before handing it over.',
                image: _outPhoto,
                onCapture: () => _capture('out', 'the removed battery'),
              ),
              const SizedBox(height: 12),
              _CameraPhotoCard(
                label: 'Replacement battery',
                helper: 'Photograph the installed pack and its charge label.',
                image: _inPhoto,
                onCapture: () => _capture('in', 'the replacement battery'),
              ),
              const SizedBox(height: 12),
              _CameraPhotoCard(
                label: 'Scooter meter',
                helper:
                    'Show the scooter odometer and current battery reading.',
                image: _meterPhoto,
                onCapture: () => _capture('meter', 'the scooter meter'),
              ),
              const SizedBox(height: 18),
              _EvidenceField(
                controller: _station,
                label: 'BatterySmart station',
                hint: 'Station name or location',
                optional: true,
                maxLength: 100,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _outId,
                label: 'Removed pack ID',
                hint: 'Printed on the old battery',
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the ID from the removed battery.'
                    : null,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _outPercent,
                label: 'Removed battery percentage',
                hint: 'Before the swap',
                suffix: '%',
                validator: _percentageValidator,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _inId,
                label: 'Replacement pack ID',
                hint: 'Printed on the new battery',
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the ID from the replacement battery.'
                    : null,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _inPercent,
                label: 'Replacement battery percentage',
                hint: 'After the swap',
                suffix: '%',
                validator: _percentageValidator,
              ),
              const SizedBox(height: 12),
              _EvidenceField(
                controller: _odometer,
                label: 'Scooter odometer',
                hint: 'Read the display',
                suffix: 'km',
                validator: (value) {
                  final number = double.tryParse(value?.trim() ?? '');
                  if (number == null ||
                      !number.isFinite ||
                      number < 0 ||
                      number > 2000000) {
                    return 'Enter the odometer reading in kilometres.';
                  }
                  return null;
                },
              ),
              if (_error != null) ...[
                const SizedBox(height: 14),
                _ErrorBanner(message: _error!),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_upload_outlined),
                label: Text(
                  _saving ? 'Uploading swap record…' : 'Save this swap',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54),
                  backgroundColor: const Color(0xFF087443),
                  foregroundColor: Colors.white,
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'The record is marked rider-submitted and waits for EVUDDY station and battery-pack verification.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EvidenceIntro extends StatelessWidget {
  const _EvidenceIntro({
    required this.icon,
    required this.title,
    required this.body,
    required this.bookingId,
  });

  final IconData icon;
  final String title;
  final String body;
  final String bookingId;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(22),
      gradient: const LinearGradient(
        colors: [Color(0xFFEFFAF5), Color(0xFFF2F8FF)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      border: Border.all(color: const Color(0xFFD5E9E1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: const Color(0xFF087443)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          body,
          style: const TextStyle(color: Color(0xFF475569), height: 1.45),
        ),
        const SizedBox(height: 10),
        Text(
          'BOOKING  $bookingId',
          style: const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
      ],
    ),
  );
}

class _CameraPhotoCard extends StatelessWidget {
  const _CameraPhotoCard({
    required this.label,
    required this.helper,
    required this.image,
    required this.onCapture,
  });

  final String label;
  final String helper;
  final File? image;
  final VoidCallback onCapture;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFE2E8F0)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x080F172A),
          blurRadius: 16,
          offset: Offset(0, 6),
        ),
      ],
    ),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 76,
            height: 76,
            child: image == null
                ? const ColoredBox(
                    color: Color(0xFFF1F5F9),
                    child: Icon(
                      Icons.photo_camera_outlined,
                      color: Color(0xFF64748B),
                      size: 28,
                    ),
                  )
                : Image.file(image!, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                helper,
                style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: onCapture,
                icon: Icon(
                  image == null
                      ? Icons.camera_alt_outlined
                      : Icons.refresh_rounded,
                  size: 17,
                ),
                label: Text(image == null ? 'Open camera' : 'Retake'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: const Color(0xFF111827),
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _EvidenceField extends StatelessWidget {
  const _EvidenceField({
    required this.controller,
    required this.label,
    required this.hint,
    this.suffix,
    this.validator,
    this.optional = false,
    this.maxLength = 30,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final String? suffix;
  final String? Function(String?)? validator;
  final bool optional;
  final int maxLength;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    keyboardType: suffix == null
        ? TextInputType.text
        : const TextInputType.numberWithOptions(decimal: true),
    textCapitalization: TextCapitalization.characters,
    maxLength: maxLength,
    validator:
        validator ??
        (value) => !optional && (value == null || value.trim().isEmpty)
            ? 'This field is required.'
            : null,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      counterText: '',
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
  );
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF1F2),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFFECDD3)),
    ),
    child: Text(
      message,
      style: const TextStyle(
        color: Color(0xFF9F1239),
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
