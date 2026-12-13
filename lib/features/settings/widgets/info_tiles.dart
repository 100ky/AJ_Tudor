import 'package:flutter/material.dart';
import '../../../core/app_theme.dart';
import '../../../core/widgets/glass_container.dart';

/// Verze aplikace.
class AppInfoCard extends StatelessWidget {
  const AppInfoCard({super.key});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: AppTheme.textSecondary, size: 20),
          const SizedBox(width: 12),
          Text('Verze', style: AppTheme.font(color: AppTheme.textPrimary)),
          const Spacer(),
          Text(
            '0.1.0 - Dev Preview',
            style: AppTheme.font(color: AppTheme.textSecondary, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
