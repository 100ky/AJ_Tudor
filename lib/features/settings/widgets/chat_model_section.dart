import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/app_theme.dart';
import '../../../core/config_providers.dart';
import '../../../core/gemini_models.dart';
import '../../../core/widgets/glass_container.dart';

/// Volba modelu pro textové úlohy. Hlasový mód a dril mají vlastní modely.
class ChatModelSection extends ConsumerWidget {
  const ChatModelSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GlassContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Platí pro témata, scénáře, kartičky a chat nad lekcí. Hlasový mód a Dril mají vlastní modely.',
            style: AppTheme.font(
              fontSize: 13,
              color: AppTheme.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.surfaceRaised,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.hairline),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: ref.watch(modelProvider),
                icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppTheme.textSecondary),
                style: AppTheme.font(
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textPrimary,
                  fontSize: 14,
                ),
                dropdownColor: AppTheme.surface,
                borderRadius: BorderRadius.circular(14),
                items: [
                  for (final MapEntry(key: model, value: label) in GeminiModels.chatModels.entries)
                    DropdownMenuItem(value: model, child: Text(label)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    ref.read(modelProvider.notifier).saveModel(value);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Změněn model na: ${GeminiModels.chatModels[value]}')),
                    );
                  }
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
