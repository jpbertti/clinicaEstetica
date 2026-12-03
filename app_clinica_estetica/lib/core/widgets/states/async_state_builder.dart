import 'package:flutter/material.dart';
import 'empty_state.dart';
import 'error_state.dart';
import 'loading_state.dart';

/// Consolida loading / error / empty / data num único widget.
///
/// Ordem de decisão:
/// 1. Se [error] != null → [ErrorState] com [onRetry].
/// 2. Se [isLoading] == true e [data] for null/vazio → [LoadingState].
/// 3. Se [data] for null ou [isEmpty] retornar true → [EmptyState].
/// 4. Caso contrário → [builder] recebendo o dado.
///
/// Para `T = List<X>`, basta passar `isEmpty: (l) => l.isEmpty`.
class AsyncStateBuilder<T> extends StatelessWidget {
  final bool isLoading;
  final Object? error;
  final T? data;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback? onRetry;
  final bool Function(T data)? isEmpty;
  final String emptyMessage;
  final String? emptySecondaryMessage;
  final IconData emptyIcon;
  final Widget? emptyAction;
  final LoadingVariant loadingVariant;
  final String? errorMessage;

  const AsyncStateBuilder({
    super.key,
    required this.isLoading,
    required this.error,
    required this.data,
    required this.builder,
    this.onRetry,
    this.isEmpty,
    this.emptyMessage = 'Nada para mostrar',
    this.emptySecondaryMessage,
    this.emptyIcon = Icons.inbox_outlined,
    this.emptyAction,
    this.loadingVariant = LoadingVariant.spinner,
    this.errorMessage,
  });

  bool get _hasData {
    if (data == null) return false;
    if (isEmpty != null) return !isEmpty!(data as T);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return ErrorState(
        error: error!,
        onRetry: onRetry,
        message: errorMessage,
      );
    }
    if (isLoading && !_hasData) {
      return LoadingState(variant: loadingVariant);
    }
    if (!_hasData) {
      return EmptyState(
        message: emptyMessage,
        secondaryMessage: emptySecondaryMessage,
        icon: emptyIcon,
        action: emptyAction,
      );
    }
    return builder(context, data as T);
  }
}
