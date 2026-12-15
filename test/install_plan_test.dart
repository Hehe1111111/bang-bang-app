import 'package:flutter_test/flutter_test.dart';
import 'package:bang_bang/models/models.dart';
import 'package:bang_bang/services/install_plan.dart';

void main() {
  const hero = HeroEntry(
    defaultSkins: [
      DefaultSkin(skinInfo: 1, sc: 'def1'),
      DefaultSkin(skinInfo: 9, sc: 'def9'),
    ],
    skinToSkin: [
      [
        SkinToSkin(skinInfo: 2, sc: 'back2'),
        SkinToSkin(skinInfo: 9, sc: 'a'),
        SkinToSkin(skinInfo: 8, sc: 'b'),
      ],
      [
        SkinToSkin(skinInfo: 3, sc: 'back3'),
        SkinToSkin(skinInfo: 9, sc: 'c'),
      ],
    ],
  );

  test('skin with targets gets slot options and default', () {
    final plan = installPlanFor(hero, 9);
    expect(plan.needsChoice, isTrue);
    expect(plan.defaultSc, 'def9');
    expect(plan.slots.map((s) => s.slotSkinId), [2, 3]);
    expect(plan.slotFor(3)!.targetSc, 'c');
    expect(plan.slotFor(3)!.restoreSc, 'back3');
    expect(plan.slotFor(7), isNull);
  });

  test('every target of a group is reachable', () {
    final plan = installPlanFor(hero, 8);
    expect(plan.slots.single.targetSc, 'b');
    expect(plan.defaultSc, '');
  });

  test('skin without targets behaves as before', () {
    final plan = installPlanFor(hero, 1);
    expect(plan.needsChoice, isFalse);
    expect(plan.defaultSc, 'def1');
  });
}
