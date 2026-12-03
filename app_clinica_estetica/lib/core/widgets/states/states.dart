/// Estados assíncronos padronizados.
///
/// Padrão único para loading, empty, error em listas/dashboards.
/// Use [AsyncStateBuilder] como API principal — ele decide qual widget
/// renderizar com base no estado (loading → error → empty → data).
///
/// Widgets individuais ([LoadingState], [EmptyState], [ErrorState])
/// também podem ser usados diretamente em layouts customizados (e.g.,
/// telas com múltiplas fontes de dados em `Future.wait`).
library;

export 'async_state_builder.dart';
export 'empty_state.dart';
export 'error_state.dart';
export 'loading_state.dart';
