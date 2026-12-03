import 'package:flutter/material.dart';
import 'package:app_clinica_estetica/core/theme/app_button_styles.dart';
import 'package:app_clinica_estetica/core/theme/app_colors.dart';
import 'package:app_clinica_estetica/core/utils/string_utils.dart';

/// Diálogo de finalização de pagamento compartilhado entre admin e profissional.
///
/// Devolve um Map pronto pra ser feito merge no UPDATE de `agendamentos`:
/// - valor_original  (preço antes do desconto)
/// - desconto_valor  (R$, sempre — o toggle R$/% é só de input)
/// - desconto_motivo (string, null se não houve desconto)
/// - valor_total     (já com desconto aplicado)
/// - forma_pagamento, parcelas, convenio_nome, observacoes
///
/// Caller é responsável por preencher `desconto_aplicado_por` e
/// `desconto_aplicado_em` quando `desconto_valor > 0`.
Future<Map<String, dynamic>?> showPaymentDialog({
  required BuildContext context,
  required Map<String, dynamic> appointment,
  required double descontoMaximoPercentual,
}) {
  // Valor original = valor_original do registro (preferencial), ou valor_total
  // atual, ou preço do serviço — nessa ordem de fallback.
  final double valorOriginal =
      (appointment['valor_original'] as num?)?.toDouble() ??
          (appointment['valor_total'] as num?)?.toDouble() ??
          (appointment['servicos']?['preco'] as num?)?.toDouble() ??
          0;

  final double descontoInicial =
      (appointment['desconto_valor'] as num?)?.toDouble() ?? 0;

  String formaPagamento = appointment['forma_pagamento'] ?? 'dinheiro';
  int parcelas = appointment['parcelas'] ?? 1;
  // Tipo do desconto persistido. NULL (registros legados) cai para 'percentual'.
  String? descontoModo = (appointment['desconto_tipo'] as String?) ?? 'percentual';

  // Inicializa o input respeitando o modo escolhido originalmente:
  // - 'reais': mostra o valor em reais direto
  // - 'percentual': converte de R$ para %
  String descontoTextoInicial;
  if (descontoInicial <= 0) {
    descontoTextoInicial = '0,00';
  } else if (descontoModo == 'reais') {
    descontoTextoInicial = descontoInicial.toStringAsFixed(2).replaceAll('.', ',');
  } else {
    descontoTextoInicial = ((descontoInicial / valorOriginal) * 100)
        .toStringAsFixed(2)
        .replaceAll('.', ',');
  }
  final descontoController = TextEditingController(text: descontoTextoInicial);
  final motivoController = TextEditingController(
    text: appointment['desconto_motivo'] ?? '',
  );
  final convenioController = TextEditingController(
    text: appointment['convenio_nome'],
  );
  final observacoesController = TextEditingController(
    text: appointment['observacoes'] ?? '',
  );

  return showDialog<Map<String, dynamic>>(
    context: context,
    barrierDismissible: false,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        // Recalcula desconto em R$ a partir do input e do modo selecionado.
        double descontoEmReais() {
          final raw = double.tryParse(
                descontoController.text.replaceAll(',', '.'),
              ) ??
              0;
          if (raw < 0) return 0;
          if (descontoModo == 'reais') {
            return raw.clamp(0, valorOriginal);
          }
          // percentual
          final pct = raw.clamp(0, 100);
          return (valorOriginal * pct) / 100;
        }

        final double descontoR = descontoEmReais();
        final double valorFinal = (valorOriginal - descontoR).clamp(0, valorOriginal);
        final double descontoPct = valorOriginal > 0
            ? (descontoR / valorOriginal) * 100
            : 0;
        final bool descontoExcedeTeto =
            descontoPct > descontoMaximoPercentual + 0.001;
        final bool motivoFaltando =
            descontoR > 0 && motivoController.text.trim().isEmpty;
        final bool podeConfirmar = !descontoExcedeTeto && !motivoFaltando;

        return AlertDialog(
          title: Text(
            'Finalizar Atendimento',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: AppColors.primary,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Confirme os dados do pagamento:',
                  style: TextStyle(fontSize: 14, color: Colors.black54),
                ),
                const SizedBox(height: 20),

                // Valor original (read-only)
                _ValorOriginalRow(valorOriginal: valorOriginal),
                const SizedBox(height: 16),

                // Desconto
                Text(
                  'Desconto',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SegmentedButton<String>(
                      style: ButtonStyle(
                        visualDensity: VisualDensity.compact,
                      ),
                      segments: const [
                        ButtonSegment(value: 'reais', label: Text('R\$')),
                        ButtonSegment(value: 'percentual', label: Text('%')),
                      ],
                      selected: {descontoModo!},
                      onSelectionChanged: (s) => setDialogState(() {
                        descontoModo = s.first;
                      }),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: descontoController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          prefixText: descontoModo == 'reais' ? 'R\$ ' : null,
                          suffixText: descontoModo == 'percentual' ? '%' : null,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                        ),
                        onChanged: (_) => setDialogState(() {}),
                      ),
                    ),
                  ],
                ),
                if (descontoMaximoPercentual < 100) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Máximo permitido: ${descontoMaximoPercentual.toStringAsFixed(0)}%',
                    style: TextStyle(
                      fontSize: 11,
                      color: descontoExcedeTeto ? Colors.red : Colors.black45,
                      fontWeight: descontoExcedeTeto ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ],
                if (descontoR > 0) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: motivoController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: 'Motivo do desconto *',
                      hintText: 'Ex: Cliente fidelidade, primeira sessão...',
                      errorText: motivoFaltando ? 'Obrigatório quando há desconto' : null,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                ],

                const SizedBox(height: 16),
                // Total a pagar (read-only, recalculado)
                _TotalAPagarRow(valorFinal: valorFinal, hasDesconto: descontoR > 0),
                const SizedBox(height: 24),

                // Forma de pagamento
                const Text(
                  'Forma de Pagamento',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: formaPagamento,
                  decoration: InputDecoration(
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'dinheiro', child: Text('Dinheiro')),
                    DropdownMenuItem(value: 'pix', child: Text('PIX')),
                    DropdownMenuItem(value: 'cartao_credito', child: Text('Cartão de Crédito')),
                    DropdownMenuItem(value: 'cartao_debito', child: Text('Cartão de Débito')),
                    DropdownMenuItem(value: 'convenio', child: Text('Convênio')),
                  ],
                  onChanged: (val) {
                    setDialogState(() {
                      formaPagamento = val!;
                      if (formaPagamento != 'cartao_credito') parcelas = 1;
                    });
                  },
                ),

                if (formaPagamento == 'cartao_credito') ...[
                  const SizedBox(height: 20),
                  const Text(
                    'Parcelamento',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    initialValue: parcelas,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    items: List.generate(18, (i) => i + 1)
                        .map((p) => DropdownMenuItem(
                              value: p,
                              child: Text(p == 1 ? 'À Vista (1x)' : 'Parcelado ($p x)'),
                            ))
                        .toList(),
                    onChanged: (val) => setDialogState(() => parcelas = val!),
                  ),
                ],
                if (formaPagamento == 'convenio') ...[
                  const SizedBox(height: 20),
                  TextField(
                    controller: convenioController,
                    decoration: InputDecoration(
                      labelText: 'Nome do Convênio',
                      hintText: 'Ex: Unimed, Amil...',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                TextField(
                  controller: observacoesController,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: 'Observações',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: AppButtonStyles.cancelButtonStyle(),
              child: Text(
                StringUtils.toTitleCase('Cancelar'),
                style: AppButtonStyles.cancelTextStyle(),
              ),
            ),
            ElevatedButton(
              onPressed: podeConfirmar
                  ? () {
                      Navigator.pop(context, {
                        'valor_original': valorOriginal,
                        'desconto_valor': descontoR,
                        'desconto_tipo': descontoR > 0 ? descontoModo : null,
                        'desconto_motivo': descontoR > 0 ? motivoController.text.trim() : null,
                        'valor_total': valorFinal,
                        'forma_pagamento': formaPagamento,
                        'parcelas': parcelas,
                        'convenio_nome': formaPagamento == 'convenio' ? convenioController.text : null,
                        'observacoes': observacoesController.text,
                      });
                    }
                  : null,
              style: AppButtonStyles.primary(),
              child: Text(StringUtils.toTitleCase('Confirmar e Finalizar')),
            ),
          ],
        );
      },
    ),
  );
}

class _ValorOriginalRow extends StatelessWidget {
  final double valorOriginal;
  const _ValorOriginalRow({required this.valorOriginal});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text(
          'Valor original',
          style: TextStyle(fontSize: 14, color: Colors.black54),
        ),
        Text(
          'R\$ ${valorOriginal.toStringAsFixed(2).replaceAll('.', ',')}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

class _TotalAPagarRow extends StatelessWidget {
  final double valorFinal;
  final bool hasDesconto;
  const _TotalAPagarRow({required this.valorFinal, required this.hasDesconto});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: hasDesconto
            ? AppColors.accent.withValues(alpha: 0.1)
            : AppColors.primary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Total a pagar',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          Text(
            'R\$ ${valorFinal.toStringAsFixed(2).replaceAll('.', ',')}',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: hasDesconto ? AppColors.accent : AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }
}
