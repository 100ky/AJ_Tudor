import 'package:flutter/material.dart';
import '../../../core/app_theme.dart';
import '../../../core/utils/czech_plural.dart';
import '../../../data/repositories/drill_repository.dart';
import '../grammar_drill_controller.dart';

/// Jak dril dopadl, když student přeložil všechny věty: co se povedlo, kdy se vrátí
/// nezvládnuté a tlačítko pro další věty.
class DrillSummary extends StatelessWidget {
  final List<DrillItem> sentences;
  final VoidCallback onNext;

  const DrillSummary({super.key, required this.sentences, required this.onNext});

  @override
  Widget build(BuildContext context) {
    final wrong = sentences.where((s) => s.correct == false).length;
    const days = DrillRepository.returnAfterDays;
    final returnsIn = 'za $days\u00A0${czechPlural(days, 'den', 'dny', 'dní')}'; // číslo nezůstane na konci řádku samo
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            wrong == 0
                ? 'Všechno správně.'
                : 'Správně ${sentences.length - wrong}, špatně $wrong. '
                    '${wrong == 1 ? 'Nezvládnutá věta se ti vrátí' : 'Nezvládnuté věty se ti vrátí'} $returnsIn.',
            style: AppTheme.font(fontSize: 14, color: AppTheme.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 10),
          OutlinedButton(onPressed: onNext, child: const Text('Další věty')),
        ],
      ),
    );
  }
}
