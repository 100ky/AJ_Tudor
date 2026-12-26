import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/app_theme.dart';
import '../../../services/agents/topic_preparation_agent.dart';

/// Podrobnosti „Připravené téma“: po jednom tématu z minulých lekcí, náhodném a ze zpráv.
/// Vybraným tématem začne hovor.
class TopicOffersTab extends ConsumerWidget {
  const TopicOffersTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(topicPreparationAgentProvider);
    final agent = ref.read(topicPreparationAgentProvider.notifier);
    final selectedKind = state.topic?.kind;

    return Column(
      key: const ValueKey('topic_offers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final kind in TopicKind.values) ...[
          if (kind != TopicKind.values.first) const Divider(height: 1, thickness: 1, color: AppTheme.hairline),
          _TopicRow(
            kind: kind,
            topic: state.topics[kind],
            selected: kind == selectedKind,
            preparing: state.preparing.contains(kind),
            error: state.errors[kind],
            onSelect: () {
              if (kind == selectedKind) return;
              HapticFeedback.selectionClick();
              agent.selectTopic(kind);
            },
            onRefresh: () {
              HapticFeedback.lightImpact();
              agent.refreshTopic(kind);
            },
          ),
        ],
      ],
    );
  }
}

/// Jedno nabídnuté téma. Vybrané ukazuje i úvodní větu tutora a výměnu za jiné.
class _TopicRow extends StatelessWidget {
  final TopicKind kind;
  final PreparedTopic? topic;
  final bool selected;
  final bool preparing;
  final String? error;
  final VoidCallback onSelect;
  final VoidCallback onRefresh;

  const _TopicRow({
    required this.kind,
    required this.topic,
    required this.selected,
    required this.preparing,
    required this.error,
    required this.onSelect,
    required this.onRefresh,
  });

  String get _refreshLabel => switch (kind) {
        TopicKind.past => 'Jiné téma',
        TopicKind.random => 'Jiné náhodné téma',
        TopicKind.news => 'Jiná zpráva',
      };

  @override
  Widget build(BuildContext context) {
    final topic = this.topic;
    final error = this.error;
    final caption = AppTheme.font(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppTheme.textSecondary);
    final muted = AppTheme.font(fontSize: 14, color: AppTheme.textSecondary, height: 1.45);

    // Dosavadní téma zůstane vidět i během přípravy nového: hovor ho použije, dokud
    // nové nedorazí (při přetížených modelech příprava trvala skoro minutu)
    final Widget? action = preparing
        ? Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8)),
                const SizedBox(width: 10),
                Text(topic == null ? 'Připravuji…' : 'Připravuji nové…', style: muted),
              ],
            ),
          )
        : selected || topic == null
            ? Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: onRefresh,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(topic == null ? 'Připravit' : _refreshLabel),
                ),
              )
            : null;

    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(topic?.caption(DateTime.now()) ?? kind.label, style: caption),
                if (topic != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    topic.title,
                    style: AppTheme.font(
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? AppTheme.textPrimary : AppTheme.textSecondary,
                      height: 1.3,
                    ),
                  ),
                ],
                if (topic != null && selected) ...[
                  const SizedBox(height: 6),
                  Text('„${topic.openerEn}“', style: muted.copyWith(fontStyle: FontStyle.italic)),
                  if (topic.targetWordsCz.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Kartičky v tématu: ${topic.targetWordsCz.join(', ')}',
                      style: AppTheme.font(fontSize: 12, fontWeight: FontWeight.w500, color: AppTheme.primary),
                    ),
                  ],
                ],
                ?action,
                // Bez hlášky to vypadalo, že klepnutí nic neudělalo (24. 11. při přetížení Gemini)
                if (error != null)
                  Text(error, style: AppTheme.font(fontSize: 13, color: AppTheme.textSecondary, height: 1.4)),
              ],
            ),
          ),
          if (topic != null) ...[
            const SizedBox(width: 10),
            Icon(
              selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              size: 20,
              color: selected ? AppTheme.textPrimary : AppTheme.textSecondary,
            ),
          ],
        ],
      ),
    );
    if (topic == null) return content;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: InkWell(onTap: onSelect, child: content),
    );
  }
}
