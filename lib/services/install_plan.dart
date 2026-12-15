import '../models/models.dart';

/// One owned skin that a skin to skin package can be installed over.
class SlotOption {
  /// The owned skin whose files get replaced.
  final int slotSkinId;

  /// Package that turns the slot skin into the wanted skin.
  final String targetSc;

  /// Package that puts the slot skin back (the group's first entry).
  final String restoreSc;

  const SlotOption({
    required this.slotSkinId,
    required this.targetSc,
    required this.restoreSc,
  });
}

/// What installing one skin can do for a hero.
class InstallPlan {
  final List<SlotOption> slots;

  /// Normal inject package, or '' when there is none.
  final String defaultSc;

  const InstallPlan({this.slots = const [], this.defaultSc = ''});

  bool get needsChoice => slots.isNotEmpty;

  SlotOption? slotFor(int slotSkinId) {
    for (final s in slots) {
      if (s.slotSkinId == slotSkinId) return s;
    }
    return null;
  }
}

/// Slot options and default package for installing [skinId] on [hero].
/// Each skinToSkin group: first entry is the slot, the rest are targets.
InstallPlan installPlanFor(HeroEntry hero, int skinId) {
  var defaultSc = '';
  for (final d in hero.defaultSkins) {
    if (d.skinInfo == skinId && d.sc.isNotEmpty) {
      defaultSc = d.sc;
      break;
    }
  }
  final slots = <SlotOption>[];
  for (final group in hero.skinToSkin) {
    if (group.length < 2) continue;
    final slot = group.first;
    for (final t in group.skip(1)) {
      if (t.skinInfo == skinId && t.sc.isNotEmpty) {
        slots.add(SlotOption(
          slotSkinId: slot.skinInfo,
          targetSc: t.sc,
          restoreSc: slot.sc,
        ));
        break;
      }
    }
  }
  return InstallPlan(slots: slots, defaultSc: defaultSc);
}
