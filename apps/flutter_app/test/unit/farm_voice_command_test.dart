import 'package:flutter_test/flutter_test.dart';

import 'package:neurosense_x/core/accessibility/voice_command_router.dart';
import 'package:neurosense_x/features/farm/domain/farm_models.dart';

void main() {
  test('count sheep parses', () {
    final m = parseVoiceNavigationCommand('count sheep');
    expect(m, isNotNull);
    expect(m!.farmAction, FarmVoiceAction.countSheep);
    expect(m.route, '/farm');
  });

  test('count hens parses', () {
    final m = parseVoiceNavigationCommand('please count hens now');
    expect(m, isNotNull);
    expect(m!.farmAction, FarmVoiceAction.countHens);
  });

  test('count cows parses', () {
    final m = parseVoiceNavigationCommand('count cows');
    expect(m!.farmAction, FarmVoiceAction.countCows);
  });

  test('count people parses', () {
    final m = parseVoiceNavigationCommand('count people');
    expect(m!.farmAction, FarmVoiceAction.countPeople);
  });

  test('save farm count parses', () {
    final m = parseVoiceNavigationCommand('save farm count');
    expect(m!.farmAction, FarmVoiceAction.saveCount);
  });

  test('show last count parses', () {
    final m = parseVoiceNavigationCommand('show last count');
    expect(m!.farmAction, FarmVoiceAction.showLastCount);
  });

  test('farm manager opens', () {
    final m = parseVoiceNavigationCommand('open farm manager');
    expect(m, isNotNull);
    expect(m!.route, '/farm');
  });
}
