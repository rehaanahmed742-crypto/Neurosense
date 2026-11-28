import 'package:flutter_test/flutter_test.dart';
import 'package:neurosense_x/features/sharedcontext/data/ice_medical_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IceMedicalProfile', () {
    test('defaultProfile provides the deaf/non-speaking prompt and roundtrips JSON', () {
      const defaults = IceMedicalProfile.defaultProfile;
      expect(
        defaults.quickMessage,
        "I am deaf / non-speaking. Please speak clearly into this phone's microphone or type your reply below so I can read it.",
      );
      expect(defaults.hasEmergencyContact, isFalse);
      expect(defaults.hasMedicalDetails, isFalse);

      final custom = defaults.copyWith(
        fullName: 'Asha Rao',
        emergencyContactName: 'Ravi Rao',
        emergencyContactPhone: '+91-9876543210',
        bloodGroup: 'O+',
        allergies: 'Penicillin',
        medicalNotes: 'Uses cochlear implant on right ear',
        sosDefaultMessage: 'Need urgent help. Please read screen.',
      );

      final decoded = IceMedicalProfile.fromJson(custom.toJson());
      expect(decoded, equals(custom));
      expect(decoded.hasEmergencyContact, isTrue);
      expect(decoded.hasMedicalDetails, isTrue);
    });
  });

  group('IceCardStore', () {
    test('PreferencesIceCardStore loads defaults, saves, persists under ice_medical_profile_v1, and clears', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PreferencesIceCardStore(prefs);

      final initial = await store.load();
      expect(initial, equals(IceMedicalProfile.defaultProfile));

      final updated = initial.copyWith(
        fullName: 'Meera Nair',
        bloodGroup: 'A+',
        emergencyContactName: 'Kiran Nair',
        emergencyContactPhone: '555-0199',
      );
      await store.save(updated);

      expect(prefs.getString('ice_medical_profile_v1'), isNotNull);

      final reloadedStore = PreferencesIceCardStore(prefs);
      expect(await reloadedStore.load(), equals(updated));

      await reloadedStore.clear();
      expect(prefs.getString('ice_medical_profile_v1'), isNull);
      expect(await reloadedStore.load(), equals(IceMedicalProfile.defaultProfile));
    });

    test('PreferencesIceCardStore recovers gracefully from corrupted JSON', () async {
      SharedPreferences.setMockInitialValues({
        'ice_medical_profile_v1': '{not valid json',
      });
      final prefs = await SharedPreferences.getInstance();
      final store = PreferencesIceCardStore(prefs);

      expect(await store.load(), equals(IceMedicalProfile.defaultProfile));
    });

    test('InMemoryIceCardStore saves and resets cleanly', () async {
      final store = InMemoryIceCardStore();
      expect(await store.load(), equals(IceMedicalProfile.defaultProfile));

      final updated = IceMedicalProfile.defaultProfile.copyWith(
        allergies: 'Peanuts',
        medicalNotes: 'Carries EpiPen',
      );
      await store.save(updated);
      expect(await store.load(), equals(updated));

      await store.clear();
      expect(await store.load(), equals(IceMedicalProfile.defaultProfile));
    });
  });
}
