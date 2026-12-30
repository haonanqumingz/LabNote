part of 'flow.dart';

const additionDraftPrefix = 'additive:';

// Only the additional operation is persisted. Recalculate from live records
// so corrections, recycling and restoring never leave a stale running total.
Map<String, List<LabStep>> groupAdditions(
  FlowState state,
  Iterable<LabStep> steps,
) {
  final grouped = <String, List<LabStep>>{};
  for (final step in steps) {
    final link = state.links[step.id];
    if (link != null && link.additive) {
      (grouped[link.parent] ??= []).add(step);
    }
  }
  return grouped;
}

// Decimal addition on the written digits, with no implicit unit conversion.
// Accept a simple unit in the value as well as a unit in the field label.
class _Quantity {
  final BigInt digits;
  final int scale;
  final String unit;
  _Quantity(this.digits, this.scale, this.unit);

  static final _number = RegExp(
    r'^([+-]?)(\d+)(?:\.(\d+))?\s*([a-zA-Zµμ°℃%\u4e00-\u9fff²³/]+)?$',
  );
  static _Quantity? parse(String? text) {
    if (text == null || text.length > 96) return null;
    final m = _number.firstMatch(text.trim());
    if (m == null) return null;
    final fraction = m[3] ?? '';
    return _Quantity(
      BigInt.parse('${m[1]}${m[2]}$fraction'),
      fraction.length,
      m[4] ?? '',
    );
  }

  _Quantity? plus(_Quantity? other) {
    if (other == null || unit != other.unit) return null;
    final places = scale > other.scale ? scale : other.scale;
    BigInt atScale(_Quantity n) =>
        n.digits * BigInt.from(10).pow(places - n.scale);
    return _Quantity(atScale(this) + atScale(other), places, unit);
  }

  String get display {
    final n = digits.abs().toString().padLeft(scale + 1, '0');
    final index = n.length - scale;
    final fraction = n.substring(index).replaceFirst(RegExp(r'0+$'), '');
    return (digits.isNegative ? '-' : '') +
        n.substring(0, index) +
        (fraction.isEmpty ? '' : '.$fraction') +
        (unit.isEmpty ? '' : ' $unit');
  }
}

class AdditionSummary {
  final LabStep base;
  final List<LabStep> steps;
  final FlowState state;
  AdditionSummary(this.base, this.steps, this.state);

  static bool numeric(String? value) => _Quantity.parse(value) != null;
  static bool defaultSum(String field) {
    final name = field.split(RegExp(r'[(（\[]')).first.trim();
    return RegExp(
          r'(时长|时间|次数|循环数|周期数|剂量|duration|cycles?|dose|time)$',
          caseSensitive: false,
        ).hasMatch(name) &&
        !RegExp(r'(开始|结束|完成|间隔)时间$').hasMatch(name);
  }

  late final Set<String> defaults = {
    for (final e in base.fields.entries)
      if (numeric(e.value) && defaultSum(e.key)) e.key,
  };

  _Quantity? _sum(String key, {String? next}) {
    var value = _Quantity.parse(base.fields[key]);
    var included = false;
    for (final step in steps) {
      final fields = state.links[step.id]?.sumFields;
      if (!(fields?.contains(key) ?? defaultSum(key)) ||
          !step.fields.containsKey(key))
        continue;
      value = value?.plus(_Quantity.parse(step.fields[key]));
      included = true;
    }
    if (next != null) return value?.plus(_Quantity.parse(next));
    return included ? value : null;
  }

  String? preview(String key, String input) => _sum(key, next: input)?.display;
  late final Map<String, String> totals = {
    for (final key in base.fields.keys)
      if (_sum(key) case final value?) key: value.display,
  };
  String get countLabel => '含补做 ${steps.length} 次';
  String get label => [
    countLabel,
    for (final e in totals.entries) '${e.key} 累计 ${e.value}',
  ].join(' · ');
}

extension AdditionRoute on SampleRoute {
  bool canSupplement(FlowEvent e) =>
      status == '进行中' &&
      e.link.parent.isEmpty &&
      active.any((a) => a.key == e.key) &&
      (e.link.task.isEmpty || current[e.link.task]?.key == e.key);
}

extension AdditionWorkspace on FlowWorkspace {
  Future<void> supplement(
    String id,
    FlowEvent original,
    LabStep step, {
    Set<String>? sumFields,
  }) async {
    final r = route(id);
    final root = r.byKey[original.key];
    if (data.archived ||
        root == null ||
        !r.canSupplement(root) ||
        original.record.revision != root.record.revision) {
      throw StateError('原工艺或样品状态已变化，请重新核对。');
    }
    if (step.kind != 'process' ||
        step.inherited ||
        step.deletedAt != null ||
        step.sampleIds.length != 1 ||
        step.sampleIds.single != id ||
        r.state.links.containsKey(step.id) ||
        step.time.isBefore(root.step.time)) {
      throw const FormatException('请核对补做的样品和时间，补做不能早于原工艺。');
    }
    final summary = r.summaryFor(root);
    final selected = <String>{};
    for (final field in sumFields ?? summary.defaults) {
      final value = step.fields[field];
      if (value == null || value.trim().isEmpty) continue;
      if (summary.preview(field, value) == null) {
        throw FormatException('「$field」无法累计，请核对数值、单位，或取消勾选累计。');
      }
      selected.add(field);
    }
    final links = {
      ...r.state.links,
      root.key: root.link,
      // A supplement belongs to one execution, never to the next attempt.
      step.id: FlowLink(
        additive: true,
        parent: root.key,
        stage: root.link.stage,
        sumFields: Set.unmodifiable(selected),
      ),
    };
    await _write(
      changed: {id: r.state.edit(links: links)},
      append: [step],
    );
  }
}
