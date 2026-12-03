import 'package:flutter/material.dart';
import 'package:app_clinica_estetica/core/theme/app_dimensions.dart';

/// Estado vazio padronizado: ícone + mensagem + ação opcional.
///
/// Use quando uma lista está vazia ou um filtro não retornou nada.
class EmptyState extends StatelessWidget {
  final String message;
  final String? secondaryMessage;
  final IconData icon;
  final Widget? action;

  const EmptyState({
    super.key,
    required this.message,
    this.secondaryMessage,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 72,
              color: theme.colorScheme.outline.withValues(alpha: 0.6),
            ),
            const SizedBox(height: AppSpacing.l),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (secondaryMessage != null) ...[
              const SizedBox(height: AppSpacing.s),
              Text(
                secondaryMessage!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: AppSpacing.l),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
