import 'package:flutter/material.dart';

import '../../data/database.dart';
import '../../data/deposit_rules.dart';
import 'section_heading.dart';

/// Minimum drop-off deposit, with optional amounts per category.
class DepositSettings extends StatefulWidget {
  const DepositSettings({super.key, required this.database});

  final AppDatabase database;

  @override
  State<DepositSettings> createState() => _DepositSettingsState();
}

class _DepositSettingsState extends State<DepositSettings> {
  DepositRules _rules = const DepositRules();
  List<String> _categories = const [];
  final TextEditingController _default = TextEditingController();
  final Map<String, TextEditingController> _controllers = {};
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rules = await loadDepositRules(widget.database);
    final categories = await depositCategoryNames(widget.database);
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _categories = categories;
      _default.text = _format(rules.defaultCents);
      for (final category in categories) {
        _controllers[category] = TextEditingController(
          text: rules.byCategory.containsKey(category)
              ? _format(rules.byCategory[category]!)
              : '',
        );
      }
    });
  }

  @override
  void dispose() {
    _default.dispose();
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  static String _format(int cents) => (cents / 100).toStringAsFixed(2);

  static int? _parse(String text) {
    final value = double.tryParse(
      text.trim().replaceAll(',', '').replaceAll('\$', ''),
    );
    if (value == null || !value.isFinite || value <= 0) return null;
    return (value * 100).round();
  }

  Future<void> _save() async {
    final fallback = _parse(_default.text);
    if (fallback == null) {
      setState(() => _status = 'Enter a default deposit greater than zero.');
      return;
    }
    var rules = DepositRules(defaultCents: fallback);
    for (final category in _categories) {
      rules = rules.withCategory(
        category,
        _parse(_controllers[category]!.text),
      );
    }
    await saveDepositRules(widget.database, rules);
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _status = 'Deposits saved.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeading(title: 'Deposits'),
        const Text(
          'The minimum deposit taken when a device is dropped off. Leave a '
          'category blank to use the default.',
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: 220,
          child: TextField(
            key: const Key('deposit-default'),
            controller: _default,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Default deposit',
              prefixText: '\$',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final category in _categories)
              SizedBox(
                width: 220,
                child: TextField(
                  key: Key('deposit-category-$category'),
                  controller: _controllers[category],
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: category,
                    prefixText: '\$',
                    hintText: _format(_rules.defaultCents),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton(
              key: const Key('deposit-save'),
              onPressed: _save,
              child: const Text('Save deposits'),
            ),
            if (_status != null) ...[
              const SizedBox(width: 12),
              Text(_status!),
            ],
          ],
        ),
      ],
    );
  }
}
