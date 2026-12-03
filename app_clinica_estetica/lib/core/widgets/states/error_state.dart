import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:app_clinica_estetica/core/theme/app_dimensions.dart';

/// Estado de erro padronizado: ícone + mensagem amigável + retry opcional.
///
/// Em debug, mostra detalhes técnicos do erro num [ExpansionTile].
/// Em release, apenas a mensagem amigável.
class ErrorState extends StatelessWidget {
  final Object error;
  final VoidCallback? onRetry;
  final String? message;

  const ErrorState({
    super.key,
    required this.error,
    this.onRetry,
    this.message,
  });

  String _friendlyMessage() {
    if (message != null) return message!;
    final raw = error.toString().toLowerCase();
    if (raw.contains('socketexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('clientexception') ||
        raw.contains('network')) {
      return 'Sem conexão com a internet.\nVerifique sua rede e tente novamente.';
    }
    if (raw.contains('timeout')) {
      return 'A operação demorou demais.\nTente novamente em instantes.';
    }
    if (raw.contains('jwt') || raw.contains('unauthorized') || raw.contains('401')) {
      return 'Sua sessão expirou.\nFaça login novamente.';
    }
    if (raw.contains('row-level security') || raw.contains('42501')) {
      return 'Você não tem permissão para acessar este recurso.';
    }
    return 'Não foi possível carregar.\nTente novamente em instantes.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.l),
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              size: 72,
              color: theme.colorScheme.error.withValues(alpha: 0.8),
            ),
            const SizedBox(height: AppSpacing.l),
            Text(
              _friendlyMessage(),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (onRetry != null) ...[
              const SizedBox(height: AppSpacing.l),
              ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Tentar novamente'),
              ),
            ],
            if (kDebugMode) ...[
              const SizedBox(height: AppSpacing.l),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ExpansionTile(
                  title: Text(
                    'Detalhes técnicos (debug)',
                    style: theme.textTheme.bodySmall,
                  ),
                  childrenPadding: const EdgeInsets.all(AppSpacing.m),
                  children: [
                    SelectableText(
                      error.toString(),
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
