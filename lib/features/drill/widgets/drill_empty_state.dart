import 'package:flutter/material.dart';
import '../../../core/app_theme.dart';
import '../../../core/utils/czech_plural.dart';
import '../../../core/widgets/grouped_section.dart';
import '../../../data/database/app_database.dart';
import '../grammar_drill_controller.dart';

/// Prázdný stav drilu: co se dnes procvičí a rychlé spuštění.
class DrillEmptyState extends StatelessWidget {
  /// Nejčastější chyba studenta; null, dokud žádná není.
  final DrillFocus? focus;

  /// Kolik nezvládnutých vět se dnes vrací z minula.
  final int returning;
  final String level;
  final bool isLoading;

  /// Spustí dril na opakující se chyby.
  final VoidCallback onStart;

  /// Spustí dril na konkrétní téma.
  final ValueChanged<String> onStartTopic;

  const DrillEmptyState({
    super.key,
    required this.focus,
    required this.returning,
    required this.level,
    required this.isLoading,
    required this.onStart,
    required this.onStartTopic,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.surface,
                border: Border.all(color: AppTheme.hairline),
              ),
              child: const Icon(
                Icons.psychology_alt_rounded,
                size: 32,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Gramatická cvičebna',
              style: AppTheme.font(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tutor ti vysvětlí pravidlo, zadá 3 krátké české věty k překladu a hned je opraví. Co se nepovede, za pár dní vrátí.',
              textAlign: TextAlign.center,
              style: AppTheme.font(
                fontSize: 13.5,
                color: AppTheme.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),

            _FocusSection(focus: focus, returning: returning, level: level),

            const SizedBox(height: 18),

            // Hlavní tlačítko pro spuštění drilu
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: isLoading ? null : onStart,
                icon: isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.background,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(isLoading ? 'Připravuji dril...' : 'Spustit gramatický dril'),
              ),
            ),

            const SizedBox(height: 14),

            // Rychlé chipsy pro konkrétní témata
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final topic in const [
                  'Předpřítomný čas (Present Perfect)',
                  'Podmínkové věty (Conditionals)',
                  'Předložky času a místa (in, at, on)',
                ])
                  ActionChip(
                    onPressed: isLoading ? null : () => onStartTopic(topic),
                    avatar: const Icon(Icons.bolt_rounded, size: 15, color: AppTheme.textSecondary),
                    label: Text(
                      topic,
                      style: AppTheme.font(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.onSurface,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Co dril procvičí: druh chyby, čerstvé příklady z hovorů a věty, které se vracejí.
class _FocusSection extends StatelessWidget {
  /// Kolik chyb z hovorů se ukáže jako příklad.
  static const int _examples = 3;

  final DrillFocus? focus;
  final int returning;
  final String level;

  const _FocusSection({required this.focus, required this.returning, required this.level});

  @override
  Widget build(BuildContext context) {
    final focus = this.focus;
    final muted = AppTheme.font(fontSize: 13.5, color: AppTheme.textSecondary, height: 1.4);
    return GroupedSection(
      children: [
        _row([
          Text(
            focus?.label ?? 'Běžná gramatika',
            style: AppTheme.font(fontSize: 16, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            focus == null
                ? 'Zatím nemáš nasbírané chyby z hlasových lekcí. Tutor vybere, co na úrovni $level dělá potíže nejčastěji.'
                : 'Tvoje nejčastější chyba z posledních hovorů',
            style: muted,
          ),
        ]),
        if (focus != null)
          for (final error in focus.errors.take(_examples)) _row(_example(error)),
        if (returning > 0)
          _row([
            Text(
              'Z minula se ti vrací $returning ${czechPlural(returning, 'věta', 'věty', 'vět')}.',
              style: muted,
            ),
          ]),
      ],
    );
  }

  static List<Widget> _example(ErrorLog error) => [
        Text(
          error.userSaid,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.font(
            fontSize: 13.5,
            color: AppTheme.error,
            decoration: TextDecoration.lineThrough,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          error.correctForm,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.font(fontSize: 14.5, fontWeight: FontWeight.w500, color: AppTheme.textPrimary),
        ),
      ];

  static Widget _row(List<Widget> children) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );
}
