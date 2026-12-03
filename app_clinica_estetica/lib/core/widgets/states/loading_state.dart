import 'package:flutter/material.dart';
import 'package:app_clinica_estetica/core/theme/app_dimensions.dart';
import 'package:app_clinica_estetica/core/widgets/skeleton_widgets.dart';

enum LoadingVariant { spinner, listSkeleton, gridSkeleton }

/// Loader padronizado.
///
/// - [LoadingVariant.spinner]: indicador circular centralizado.
/// - [LoadingVariant.listSkeleton]: 5 [CardSkeleton] empilhados (lista).
/// - [LoadingVariant.gridSkeleton]: grid 2 colunas de [CategorySkeleton].
class LoadingState extends StatelessWidget {
  final LoadingVariant variant;
  final int skeletonCount;

  const LoadingState({
    super.key,
    this.variant = LoadingVariant.spinner,
    this.skeletonCount = 5,
  });

  @override
  Widget build(BuildContext context) {
    switch (variant) {
      case LoadingVariant.spinner:
        return Center(
          child: CircularProgressIndicator(
            color: Theme.of(context).colorScheme.primary,
          ),
        );
      case LoadingVariant.listSkeleton:
        return ListView.builder(
          padding: const EdgeInsets.all(AppSpacing.m),
          itemCount: skeletonCount,
          itemBuilder: (context, index) => const CardSkeleton(),
        );
      case LoadingVariant.gridSkeleton:
        return GridView.builder(
          padding: const EdgeInsets.all(AppSpacing.m),
          itemCount: skeletonCount * 2,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: AppSpacing.m,
            crossAxisSpacing: AppSpacing.m,
          ),
          itemBuilder: (context, index) => const CategorySkeleton(),
        );
    }
  }
}
