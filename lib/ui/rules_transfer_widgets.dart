/// Export / import rules sections, shared by Locked, Blocker
/// and onboarding (one foundation, page-inside-page like every
/// other section). Export is rules-only JSON text: copy it,
/// share it, or save it as a file. Import validates first and
/// hands the parsed rules to the caller, which decides what
/// they may change (draft prefill, or tighten-only merge).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../domain/rules_export.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Export section: the rules text, Copy, and Share.
class ExportRulesSection extends StatelessWidget {
  /// Creates the export section for [contract].
  const ExportRulesSection({
    required this.contract,
    super.key,
    this.platform,
  });

  /// Contract whose rules are exported (rules only, no personal
  /// data: no goal, contacts, location or dates).
  final DisciplineContract contract;

  /// Native bridge for the system share sheet. Null = Copy only.
  final BlockerPlatform? platform;

  @override
  Widget build(BuildContext context) {
    final String text = exportRulesJson(contract);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Your rules as one text. It holds rules only: no goal, '
          'no contacts, no location. Copy it, share it, or save '
          'it as a file. Import it during setup on a new phone, '
          'or here to tighten this contract.',
          style: AppType.bodySecondary,
        ),
        const SizedBox(height: AppSpacing.md),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.pastelBlue,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: SelectableText(
            text,
            style: const TextStyle(
              fontSize: 12,
              height: 1.45,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: 'Copy rules text',
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              showAppMessage(context, 'Rules copied. Paste them anywhere.');
            }
          },
        ),
        if (platform != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          SecondaryButton(
            label: 'Share rules text',
            onPressed: () async {
              final bool shared = await platform!.shareText(
                text,
                title: 'Military Proton rules',
              );
              if (!shared && context.mounted) {
                showAppMessage(
                  context,
                  'Share is not available here. Use Copy instead.',
                );
              }
            },
          ),
        ],
      ],
    );
  }
}

/// Import section: paste rules text, validate, hand over.
class ImportRulesSection extends StatefulWidget {
  /// Creates the import section. [onImport] returns an error
  /// message to show, or null when the rules were applied.
  const ImportRulesSection({
    required this.onImport,
    required this.explanation,
    required this.buttonLabel,
    super.key,
  });

  /// Applies validated rules; error string or null.
  final Future<String?> Function(ImportedRules rules) onImport;

  /// Plain explanation of what import may and may not do here.
  final String explanation;

  /// Word-labelled action, never a bare icon.
  final String buttonLabel;

  @override
  State<ImportRulesSection> createState() => _ImportRulesSectionState();
}

class _ImportRulesSectionState extends State<ImportRulesSection> {
  final TextEditingController _controller = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final ImportedRules rules;
    try {
      rules = parseImportedRules(_controller.text);
    } on FormatException catch (error) {
      showAppMessage(context, error.message);
      return;
    }
    setState(() => _busy = true);
    final String? failure = await widget.onImport(rules);
    if (!mounted) return;
    setState(() => _busy = false);
    if (failure != null) {
      showAppMessage(context, failure);
    } else {
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(widget.explanation, style: AppType.bodySecondary),
        const SizedBox(height: AppSpacing.md),
        AppTextField(
          controller: _controller,
          label: 'Paste rules text',
          hint: '{ "kind": "military-proton-rules", ... }',
          maxLines: 6,
        ),
        const SizedBox(height: AppSpacing.md),
        PrimaryButton(
          label: widget.buttonLabel,
          busy: _busy,
          onPressed: _busy ? null : _apply,
        ),
      ],
    );
  }
}
