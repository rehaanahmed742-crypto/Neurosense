import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Immutable In-Case-of-Emergency (ICE) medical and quick-communication card
/// for Deaf and non-speaking users.
class IceMedicalProfile {
  const IceMedicalProfile({
    required this.quickMessage,
    required this.fullName,
    required this.emergencyContactName,
    required this.emergencyContactPhone,
    required this.bloodGroup,
    required this.allergies,
    required this.medicalNotes,
    required this.sosDefaultMessage,
  });

  static const IceMedicalProfile defaultProfile = IceMedicalProfile(
    quickMessage:
        "I am deaf / non-speaking. Please speak clearly into this phone's microphone or type your reply below so I can read it.",
    fullName: '',
    emergencyContactName: '',
    emergencyContactPhone: '',
    bloodGroup: '',
    allergies: '',
    medicalNotes: '',
    sosDefaultMessage:
        'I need assistance. I am deaf / non-speaking. Please read my medical card or type a message on my screen.',
  );

  final String quickMessage;
  final String fullName;
  final String emergencyContactName;
  final String emergencyContactPhone;
  final String bloodGroup;
  final String allergies;
  final String medicalNotes;
  final String sosDefaultMessage;

  bool get hasEmergencyContact =>
      emergencyContactName.trim().isNotEmpty ||
      emergencyContactPhone.trim().isNotEmpty;

  bool get hasMedicalDetails =>
      bloodGroup.trim().isNotEmpty ||
      allergies.trim().isNotEmpty ||
      medicalNotes.trim().isNotEmpty;

  IceMedicalProfile copyWith({
    String? quickMessage,
    String? fullName,
    String? emergencyContactName,
    String? emergencyContactPhone,
    String? bloodGroup,
    String? allergies,
    String? medicalNotes,
    String? sosDefaultMessage,
  }) {
    return IceMedicalProfile(
      quickMessage: quickMessage ?? this.quickMessage,
      fullName: fullName ?? this.fullName,
      emergencyContactName: emergencyContactName ?? this.emergencyContactName,
      emergencyContactPhone:
          emergencyContactPhone ?? this.emergencyContactPhone,
      bloodGroup: bloodGroup ?? this.bloodGroup,
      allergies: allergies ?? this.allergies,
      medicalNotes: medicalNotes ?? this.medicalNotes,
      sosDefaultMessage: sosDefaultMessage ?? this.sosDefaultMessage,
    );
  }

  Map<String, dynamic> toJson() => {
        'quickMessage': quickMessage,
        'fullName': fullName,
        'emergencyContactName': emergencyContactName,
        'emergencyContactPhone': emergencyContactPhone,
        'bloodGroup': bloodGroup,
        'allergies': allergies,
        'medicalNotes': medicalNotes,
        'sosDefaultMessage': sosDefaultMessage,
      };

  factory IceMedicalProfile.fromJson(Map<String, dynamic> json) {
    final quickMessage = json['quickMessage'];
    final sosMessage = json['sosDefaultMessage'];
    return IceMedicalProfile(
      quickMessage: quickMessage is String
          ? quickMessage
          : defaultProfile.quickMessage,
      fullName: json['fullName'] as String? ?? '',
      emergencyContactName: json['emergencyContactName'] as String? ?? '',
      emergencyContactPhone: json['emergencyContactPhone'] as String? ?? '',
      bloodGroup: json['bloodGroup'] as String? ?? '',
      allergies: json['allergies'] as String? ?? '',
      medicalNotes: json['medicalNotes'] as String? ?? '',
      sosDefaultMessage: sosMessage is String
          ? sosMessage
          : defaultProfile.sosDefaultMessage,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IceMedicalProfile &&
          runtimeType == other.runtimeType &&
          quickMessage == other.quickMessage &&
          fullName == other.fullName &&
          emergencyContactName == other.emergencyContactName &&
          emergencyContactPhone == other.emergencyContactPhone &&
          bloodGroup == other.bloodGroup &&
          allergies == other.allergies &&
          medicalNotes == other.medicalNotes &&
          sosDefaultMessage == other.sosDefaultMessage;

  @override
  int get hashCode => Object.hash(
        quickMessage,
        fullName,
        emergencyContactName,
        emergencyContactPhone,
        bloodGroup,
        allergies,
        medicalNotes,
        sosDefaultMessage,
      );
}

/// Persistence contract for the ICE medical & quick-communication profile.
abstract class IceCardStore {
  Future<IceMedicalProfile> load();
  Future<void> save(IceMedicalProfile profile);
  Future<void> clear();
}

/// [SharedPreferences]-backed store for [IceMedicalProfile].
class PreferencesIceCardStore implements IceCardStore {
  PreferencesIceCardStore(this._preferences);

  final SharedPreferences _preferences;
  static const String storageKey = 'ice_medical_profile_v1';

  @override
  Future<IceMedicalProfile> load() async {
    final raw = _preferences.getString(storageKey);
    if (raw == null || raw.isEmpty) return IceMedicalProfile.defaultProfile;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return IceMedicalProfile.fromJson(decoded);
      }
      if (decoded is Map) {
        return IceMedicalProfile.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
      return IceMedicalProfile.defaultProfile;
    } catch (_) {
      return IceMedicalProfile.defaultProfile;
    }
  }

  @override
  Future<void> save(IceMedicalProfile profile) async {
    await _preferences.setString(storageKey, jsonEncode(profile.toJson()));
  }

  @override
  Future<void> clear() => _preferences.remove(storageKey);
}

/// In-memory [IceCardStore] useful for tests and ephemeral previews.
class InMemoryIceCardStore implements IceCardStore {
  InMemoryIceCardStore([IceMedicalProfile? initial])
      : _profile = initial ?? IceMedicalProfile.defaultProfile;

  IceMedicalProfile _profile;

  @override
  Future<IceMedicalProfile> load() async => _profile;

  @override
  Future<void> save(IceMedicalProfile profile) async {
    _profile = profile;
  }

  @override
  Future<void> clear() async {
    _profile = IceMedicalProfile.defaultProfile;
  }
}
