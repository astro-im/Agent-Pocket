part of '../../main.dart';

class _ModelVariantOption {
  final String id;
  final String label;
  const _ModelVariantOption({required this.id, required this.label});
}

class _ModelFamilyGroup {
  final String familyKey;
  final String title;
  final List<_ModelVariantOption> variants;
  const _ModelFamilyGroup({
    required this.familyKey,
    required this.title,
    required this.variants,
  });

  bool containsModel(String id) => variants.any((v) => v.id == id);
}

const Set<String> _kModelVariantTokens = {
  'low',
  'medium',
  'high',
  'xhigh',
  'fast',
  'thinking',
  'tiered',
};

const Map<String, int> _kVariantSortOrder = {
  'default': 0,
  'low': 1,
  'low-fast': 2,
  'medium': 3,
  'medium-fast': 4,
  'high': 5,
  'high-fast': 6,
  'xhigh': 7,
  'xhigh-fast': 8,
  'tiered-high': 9,
  'tiered-xhigh': 10,
};

({String base, String variant}) _splitModelFamily(String modelId) {
  final parts = modelId.split('-');
  if (parts.length < 2) return (base: modelId, variant: '');
  var cut = parts.length;
  while (cut > 1 && _kModelVariantTokens.contains(parts[cut - 1].toLowerCase())) {
    cut--;
  }
  if (cut == parts.length) return (base: modelId, variant: '');
  return (
    base: parts.sublist(0, cut).join('-'),
    variant: parts.sublist(cut).join('-'),
  );
}

String _formatVariantLabel(String variant, AppL10n l) {
  if (variant.isEmpty) return l.t('标准', 'Standard');
  return variant.split('-').map((tok) {
    switch (tok.toLowerCase()) {
      case 'low':
        return 'Low';
      case 'medium':
        return 'Medium';
      case 'high':
        return 'High';
      case 'xhigh':
        return 'XHigh';
      case 'fast':
        return 'Fast';
      case 'tiered':
        return 'Tiered';
      case 'thinking':
        return 'Thinking';
      default:
        return tok;
    }
  }).join(' ');
}

List<_ModelFamilyGroup> _groupModelsIntoFamilies(List<String> models, AppL10n l) {
  final order = <String>[];
  final buckets = <String, List<({String id, String variant})>>{};
  for (final id in models) {
    final split = _splitModelFamily(id);
    if (!buckets.containsKey(split.base)) {
      order.add(split.base);
      buckets[split.base] = [];
    }
    buckets[split.base]!.add((id: id, variant: split.variant));
  }

  final groups = <_ModelFamilyGroup>[];
  for (final key in order) {
    final items = buckets[key]!;
    if (items.length == 1) {
      final only = items.first;
      groups.add(_ModelFamilyGroup(
        familyKey: only.id,
        title: only.id,
        variants: [_ModelVariantOption(id: only.id, label: '')],
      ));
      continue;
    }
    items.sort((a, b) {
      final oa = _kVariantSortOrder[a.variant.toLowerCase()] ?? 50;
      final ob = _kVariantSortOrder[b.variant.toLowerCase()] ?? 50;
      return oa != ob ? oa.compareTo(ob) : a.variant.compareTo(b.variant);
    });
    groups.add(_ModelFamilyGroup(
      familyKey: key,
      title: key,
      variants: items
          .map((e) => _ModelVariantOption(id: e.id, label: _formatVariantLabel(e.variant, l)))
          .toList(),
    ));
  }
  return groups;
}

Future<String?> _showTwoLevelModelPicker(
  BuildContext context, {
  required List<String> models,
  required String current,
  required _PocketPalette p,
  required AppL10n l,
}) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: p.sheetBg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => _TwoLevelModelPickerBody(
      models: models,
      current: current,
      p: p,
      l: l,
    ),
  );
}

class _TwoLevelModelPickerBody extends StatefulWidget {
  final List<String> models;
  final String current;
  final _PocketPalette p;
  final AppL10n l;

  const _TwoLevelModelPickerBody({
    required this.models,
    required this.current,
    required this.p,
    required this.l,
  });

  @override
  State<_TwoLevelModelPickerBody> createState() => _TwoLevelModelPickerBodyState();
}

class _TwoLevelModelPickerBodyState extends State<_TwoLevelModelPickerBody> {
  late final List<_ModelFamilyGroup> _groups;
  String? _expandedKey;

  @override
  void initState() {
    super.initState();
    _groups = _groupModelsIntoFamilies(widget.models, widget.l);
    for (final g in _groups) {
      if (g.variants.length > 1 && g.containsModel(widget.current)) {
        _expandedKey = g.familyKey;
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final l = widget.l;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.68),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSheetTitleBar(context, l.t('选择模型', 'Select Model'), p),
            Divider(height: 1, color: p.border),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
                itemCount: _groups.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (ctx, i) => _buildFamilyRow(ctx, _groups[i]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFamilyRow(BuildContext context, _ModelFamilyGroup g) {
    if (g.variants.length == 1) return _buildSingleModelRow(context, g);
    final p = widget.p;
    final l = widget.l;
    final isSelectedFamily = g.containsModel(widget.current);
    final isExpanded = _expandedKey == g.familyKey;
    final activeVariant = isSelectedFamily
        ? g.variants.firstWhere((v) => v.id == widget.current, orElse: () => g.variants.first)
        : null;

    return Container(
      decoration: BoxDecoration(
        color: isSelectedFamily ? p.accentSoft.withValues(alpha: 0.55) : p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isSelectedFamily || isExpanded ? p.accent.withValues(alpha: 0.55) : p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _expandedKey = isExpanded ? null : g.familyKey),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_outlined, size: 17, color: isSelectedFamily ? p.accent : p.text3),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      g.title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: isSelectedFamily ? FontWeight.w600 : FontWeight.w500,
                        color: isSelectedFamily ? p.accent : p.text,
                      ),
                    ),
                  ),
                  if (activeVariant != null)
                    Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: p.isDark ? 0.24 : 0.14),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(activeVariant.label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.accent)),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(l.t('${g.variants.length} 档', '${g.variants.length}'), style: TextStyle(fontSize: 11.5, color: p.text3)),
                    ),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.text2,
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded) _buildVariantPills(context, g, p),
        ],
      ),
    );
  }

  Widget _buildSingleModelRow(BuildContext context, _ModelFamilyGroup g) {
    final p = widget.p;
    final onlyId = g.variants.first.id;
    final selected = widget.current == onlyId;
    return Material(
      color: selected ? p.accentSoft : p.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.pop(context, onlyId),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 17, color: selected ? p.accent : p.text3),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  g.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? p.accent : p.text,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check_rounded, size: 18, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVariantPills(BuildContext context, _ModelFamilyGroup g, _PocketPalette p) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 11),
      child: Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final v in g.variants)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => Navigator.pop(context, v.id),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                decoration: BoxDecoration(
                  color: v.id == widget.current ? p.accent : p.surface2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: v.id == widget.current ? p.accent : p.border),
                ),
                child: Text(
                  v.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: v.id == widget.current ? FontWeight.w600 : FontWeight.w500,
                    color: v.id == widget.current ? Colors.white : p.text,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
