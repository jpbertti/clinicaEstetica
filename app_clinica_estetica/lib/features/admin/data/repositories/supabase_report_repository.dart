import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:app_clinica_estetica/core/app_config.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:app_clinica_estetica/features/admin/data/models/report_models.dart';
import 'package:app_clinica_estetica/features/admin/data/repositories/report_repository.dart';

/// Agregado financeiro central usado por TODOS os relatórios.
///
/// Critério único de "receita reconhecida":
///   - agendamento com `status = 'concluido'` E `pago = true`
///     filtrado por **`data_pagamento`** (data efetiva no caixa, não data
///     do atendimento — agendamento de amanhã pago hoje cai no relatório
///     de hoje)
///   - pacote contratado com `status != 'cancelado'`, filtrado por `criado_em`
///   - venda de produto, filtrada por `criado_em` (produto é vendido no ato)
///
/// Quando `professionalId != null` o agregado representa a **comissão**
/// do profissional, não a receita bruta — `revenue`/`revenueByDay`/
/// `revenueByService`/etc passam a somar `valor_comissao` em vez de
/// `valor_total`. Comissão é **bruta** (% × valor cheio, sem desconto
/// de taxa de cartão).
///
/// Todas as somas usam `valor_comissao` persistido em banco (que agora é
/// mantido coerente pela trigger `fn_recalcular_comissao_agendamento`).
class _FinancialAggregate {
  double revenue = 0;
  double originalRevenue = 0;
  double discounts = 0;
  double taxes = 0;
  double commissions = 0;
  int appointmentsCount = 0;

  final Map<String, double> revenueByDay = {};
  final Map<String, double> revenueByProfessional = {};
  final Map<String, double> revenueByService = {};
  final Map<String, double> revenueByPaymentMethod = {};
  final Map<String, double> revenueByConvenio = {};
}

/// Acumulador mutável usado em getCommissionsReport. Convertido em
/// `ProfessionalCommission` (imutável) ao final.
class _CommissionAcc {
  final String id;
  final String name;
  final double percentageDefault;
  double totalRevenue = 0;
  double commissionBase = 0;
  double commissionAmount = 0;
  double commissionAmountBruta = 0;
  int appointmentsCount = 0;
  int productsCount = 0;

  _CommissionAcc({
    required this.id,
    required this.name,
    required this.percentageDefault,
  });

  ProfessionalCommission toReport() => ProfessionalCommission(
        professionalId: id,
        professionalName: name,
        totalRevenue: totalRevenue,
        commissionBase: commissionBase,
        commissionAmount: commissionAmount,
        commissionAmountBruta: commissionAmountBruta,
        percentage: percentageDefault,
        appointmentsCount: appointmentsCount,
        productsCount: productsCount,
      );
}

class SupabaseReportRepository implements IReportRepository {
  final _supabase = Supabase.instance.client;

  /// Lê agendamentos + pacotes + produtos e devolve o agregado consolidado.
  /// Único ponto que decide o que conta como "receita" e como "comissão".
  Future<_FinancialAggregate> _aggregateFinancials(
    DateTimeRange range, {
    String? professionalId,
  }) async {
    final agg = _FinancialAggregate();
    // Quando view do profissional, breakdowns somam comissão; admin soma gross.
    final bool isProfView = professionalId != null;

    // 1. Agendamentos: status='concluido' AND pago=true
    //    Filtro por data_pagamento (data efetiva de entrada no caixa).
    var queryAppts = _supabase
        .from('agendamentos')
        .select(
          'valor_total, valor_original, desconto_valor, '
          'data_hora, data_pagamento, status, pago, forma_pagamento, parcelas, '
          'valor_comissao, convenio_nome, '
          'profissional:perfis!profissional_id(nome_completo), '
          'servicos:servicos!servico_id(nome)',
        )
        .eq('status', 'concluido')
        .eq('pago', true)
        .gte('data_pagamento', range.start.toUtc().toIso8601String())
        .lte('data_pagamento', range.end.toUtc().toIso8601String());

    if (professionalId != null) {
      queryAppts = queryAppts.eq('profissional_id', professionalId);
    }
    final apptsData = (await queryAppts as List?) ?? [];

    for (final row in apptsData) {
      if (row is! Map<String, dynamic>) continue;
      final val = (row['valor_total'] as num?)?.toDouble() ?? 0;
      final original = (row['valor_original'] as num?)?.toDouble() ?? val;
      final desc = (row['desconto_valor'] as num?)?.toDouble() ?? 0;
      final comm = (row['valor_comissao'] as num?)?.toDouble() ?? 0;
      final method = row['forma_pagamento'] as String?;
      final parcelas = (row['parcelas'] as num?)?.toInt() ?? 1;
      final tax = _calculateTaxes(val, method, parcelas);

      // Valor que vai pra todos os breakdowns: prof vê comissão, admin vê gross.
      final breakdownVal = isProfView ? comm : val;

      agg.revenue += breakdownVal;
      agg.originalRevenue += isProfView ? comm : original;
      agg.discounts += desc;
      agg.taxes += tax;
      agg.commissions += comm;
      agg.appointmentsCount++;

      // Day key: data_pagamento (quando o dinheiro entrou).
      final dataPgStr = row['data_pagamento'] as String?;
      final date = dataPgStr != null
          ? DateTime.parse(dataPgStr).toLocal()
          : DateTime.parse(row['data_hora']).toLocal();
      final dayKey = DateFormat('yyyy-MM-dd').format(date);
      agg.revenueByDay[dayKey] = (agg.revenueByDay[dayKey] ?? 0) + breakdownVal;

      final profName = row['profissional']?['nome_completo'] ?? 'Desconhecido';
      agg.revenueByProfessional[profName] =
          (agg.revenueByProfessional[profName] ?? 0) + breakdownVal;

      final srvName = row['servicos']?['nome'] ?? 'Desconhecido';
      agg.revenueByService[srvName] =
          (agg.revenueByService[srvName] ?? 0) + breakdownVal;

      final methodDisplay = method ?? 'Não Informado';
      agg.revenueByPaymentMethod[methodDisplay] =
          (agg.revenueByPaymentMethod[methodDisplay] ?? 0) + breakdownVal;

      if (method == 'convenio' && row['convenio_nome'] != null) {
        final convName = row['convenio_nome'];
        agg.revenueByConvenio[convName] =
            (agg.revenueByConvenio[convName] ?? 0) + breakdownVal;
      }
    }

    // 2. Pacotes contratados (não cancelados)
    //    Filtro por criado_em — a tabela não tem data_pagamento separada;
    //    pacote é pago no ato da contratação.
    var queryPackages = _supabase
        .from('pacotes_contratados')
        .select('valor_pago, criado_em, status, template:pacotes_templates(comissao_percentual)')
        .neq('status', 'cancelado')
        .gte('criado_em', range.start.toUtc().toIso8601String())
        .lte('criado_em', range.end.toUtc().toIso8601String());

    if (professionalId != null) {
      queryPackages = queryPackages.eq('profissional_id', professionalId);
    }
    final packagesData = (await queryPackages as List?) ?? [];

    for (final row in packagesData) {
      if (row is! Map<String, dynamic>) continue;
      final val = (row['valor_pago'] as num?)?.toDouble() ?? 0;
      final tmpl = row['template'] as Map<String, dynamic>?;
      final commPercent = (tmpl?['comissao_percentual'] as num?)?.toDouble() ?? 0;
      final comm = val * (commPercent / 100);

      final breakdownVal = isProfView ? comm : val;

      agg.revenue += breakdownVal;
      agg.originalRevenue += breakdownVal;
      agg.commissions += comm;

      final date = DateTime.parse(row['criado_em']).toLocal();
      final dayKey = DateFormat('yyyy-MM-dd').format(date);
      agg.revenueByDay[dayKey] = (agg.revenueByDay[dayKey] ?? 0) + breakdownVal;
    }

    // 3. Vendas de produtos
    //    Filtro por criado_em — venda de produto é sempre imediata.
    //    Comissão usa valor_comissao_liquida (já persistido com taxa descontada).
    //    Para a view do prof escolhemos a comissão BRUTA: recalculamos (val * %)
    //    a partir da taxa configurada — ou caímos em valor_comissao_liquida
    //    como fallback se não tivermos o percentual do profissional aqui.
    //    Como a venda persiste apenas a líquida, usamos ela como aproximação
    //    da bruta (em produtos é tipicamente igual, sem taxa aplicada na venda).
    var queryProducts = _supabase
        .from('vendas_produtos')
        .select('valor_total, criado_em, forma_pagamento, '
            'valor_comissao_bruta, valor_comissao_liquida')
        .gte('criado_em', range.start.toUtc().toIso8601String())
        .lte('criado_em', range.end.toUtc().toIso8601String());

    if (professionalId != null) {
      queryProducts = queryProducts.eq('profissional_id', professionalId);
    }
    final productsData = (await queryProducts as List?) ?? [];

    for (final row in productsData) {
      if (row is! Map<String, dynamic>) continue;
      final val = (row['valor_total'] as num?)?.toDouble() ?? 0;
      // Para o admin, usar comissão líquida (custo real). Para o prof, bruta.
      final commLiq = (row['valor_comissao_liquida'] as num?)?.toDouble() ?? 0;
      final commBruta = (row['valor_comissao_bruta'] as num?)?.toDouble() ?? commLiq;
      final method = row['forma_pagamento'] as String?;
      final tax = _calculateTaxes(val, method, 1);

      final breakdownVal = isProfView ? commBruta : val;

      agg.revenue += breakdownVal;
      agg.originalRevenue += breakdownVal;
      agg.taxes += tax;
      agg.commissions += commLiq;

      final date = DateTime.parse(row['criado_em']).toLocal();
      final dayKey = DateFormat('yyyy-MM-dd').format(date);
      agg.revenueByDay[dayKey] = (agg.revenueByDay[dayKey] ?? 0) + breakdownVal;
    }

    return agg;
  }

  @override
  Future<FinancialReport> getFinancialReport(DateTimeRange range, {String? professionalId}) async {
    try {
      final agg = await _aggregateFinancials(range, professionalId: professionalId);

      // Período anterior (apenas para growth %), usando os mesmos critérios
      // (concluido + pago) — sem isso o growth fica enviesado pelo filtro novo.
      final duration = range.end.difference(range.start);
      final prevRange = DateTimeRange(
        start: range.start.subtract(duration),
        end: range.start.subtract(const Duration(seconds: 1)),
      );
      final prevAgg = await _aggregateFinancials(prevRange, professionalId: professionalId);

      final timeSeries = agg.revenueByDay.entries
          .map((e) => TimeSeriesData(DateTime.parse(e.key), e.value))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      return FinancialReport(
        totalRevenue: agg.revenue,
        totalOriginalRevenue: agg.originalRevenue,
        totalDiscounts: agg.discounts,
        totalTaxes: agg.taxes,
        totalCommissions: agg.commissions,
        previousPeriodRevenue: prevAgg.revenue,
        revenueByDay: timeSeries,
        revenueByProfessional: agg.revenueByProfessional,
        revenueByService: agg.revenueByService,
        revenueByPaymentMethod: agg.revenueByPaymentMethod,
        revenueByConvenio: agg.revenueByConvenio,
        totalAppointments: agg.appointmentsCount,
        isProfessionalView: professionalId != null,
      );
    } catch (e) {
      rethrow;
    }
  }

  double _calculateTaxes(double valorTotal, String? formaPagamento, int parcelas) {
    if (formaPagamento == null) return 0;
    
    switch (formaPagamento) {
      case 'pix':
        return valorTotal * (AppConfig.taxaPix / 100);
      case 'cartao_debito':
        return valorTotal * (AppConfig.taxaDebito / 100);
      case 'cartao_credito':
        if (parcelas > 1) {
          return valorTotal * (AppConfig.taxaCreditoParcelado / 100);
        } else {
          return valorTotal * (AppConfig.taxaCredito / 100);
        }
      default:
        return 0;
    }
  }

  @override
  Future<PatientReport> getPatientReport(DateTimeRange range, {String? professionalId}) async {
    try {
      // 1. Total patients
      // If professionalId is null, get all clinic patients.
      // If professionalId is not null, get patients who had at least one appointment with this professional.
      int totalPatients = 0;
      if (professionalId == null) {
        final totalRes = await _supabase.from('perfis').select('count').eq('tipo', 'cliente').single();
        totalPatients = (totalRes['count'] ?? 0) as int;
      } else {
        final res = await _supabase
            .from('agendamentos')
            .select('cliente_id')
            .eq('profissional_id', professionalId);
        final uniqueClients = ((res as List?) ?? []).map((e) => e['cliente_id']).toSet();
        totalPatients = uniqueClients.length;
      }

      // 2. New patients in range
      var queryNew = _supabase
          .from('perfis')
          .select('id, criado_em')
          .eq('tipo', 'cliente')
          .gte('criado_em', range.start.toUtc().toIso8601String())
          .lte('criado_em', range.end.toUtc().toIso8601String());

      // Note: "New patients" filtered by professional is tricky. 
      // We'll define it as patients whose FIRST appointment ever across the clinic was in this range AND with this professional.
      // But simpler: patients who had their first appointment with THIS professional in this range.
      List newPatientsData;
      if (professionalId == null) {
        newPatientsData = await queryNew;
      } else {
        // Patients who had appointments with this professional in this range
        final res = await _supabase
            .from('agendamentos')
            .select('cliente_id, data_hora')
            .eq('profissional_id', professionalId)
            .gte('data_hora', range.start.toUtc().toIso8601String())
            .lte('data_hora', range.end.toUtc().toIso8601String());
        
        final clientIds = ((res as List?) ?? []).map((e) => e['cliente_id']).toSet().toList();
        if (clientIds.isEmpty) {
          newPatientsData = [];
        } else {
          // Check if these are "new" to this professional (first appt ever with them is in this range)
          // Simplified: just patients that this professional saw for the first time in this range.
          newPatientsData = clientIds.map((id) => {'id': id, 'criado_em': range.start.toIso8601String()}).toList(); // Placeholder logic for now
        }
      }

      Map<String, int> newsByDay = {};
      for (var row in (newPatientsData as List?) ?? []) {
        if (row is! Map<String, dynamic> || row['criado_em'] == null) continue;
        final date = DateTime.parse(row['criado_em']).toLocal();
        final dayKey = DateFormat('yyyy-MM-dd').format(date);
        newsByDay[dayKey] = (newsByDay[dayKey] ?? 0) + 1;
      }

      final timeSeries = newsByDay.entries.map((e) => TimeSeriesData(DateTime.parse(e.key), e.value.toDouble())).toList();
      timeSeries.sort((a, b) => a.date.compareTo(b.date));

      // 3. Retention Rate & Recurring Patients
      var queryRecurring = _supabase
          .from('agendamentos')
          .select('cliente_id, status')
          .eq('status', 'concluido');
      
      if (professionalId != null) {
        queryRecurring = queryRecurring.eq('profissional_id', professionalId);
      }
      
      final recurringData = await queryRecurring;
      
      Map<String, int> clientAppts = {};
      for (var row in (recurringData as List?) ?? []) {
        if (row is! Map<String, dynamic>) continue;
        final cid = row['cliente_id'];
        if (cid != null) {
          clientAppts[cid.toString()] = (clientAppts[cid.toString()] ?? 0) + 1;
        }
      }
      final recurringCount = clientAppts.values.where((c) => c > 1).length;
      final retention = totalPatients == 0 ? 0.0 : (recurringCount / totalPatients) * 100;

      // 4. Inactive (no login for 90 days)
      int inactiveCount = 0;
      if (professionalId == null) {
        final threeMonthsAgo = DateTime.now().subtract(const Duration(days: 90));
        final inactiveRes = await _supabase
            .from('perfis')
            .select('count')
            .eq('tipo', 'cliente')
            .lt('ultimo_login', threeMonthsAgo.toUtc().toIso8601String())
            .single();
        inactiveCount = (inactiveRes['count'] ?? 0) as int;
      } else {
        // Inactive patients OF THIS professional
        // Defined as patients who saw this professional before but haven't returned for 90 days
        final ninetyDaysAgo = DateTime.now().subtract(const Duration(days: 90));
        // This query is more complex, leaving as 0 or simplified for now to avoid heavy logic in repo
        inactiveCount = 0; 
      }
      
      return PatientReport(
        totalPatients: totalPatients,
        newPatients: (newPatientsData as List).length,
        inactivePatients: inactiveCount,
        retentionRate: retention,
        newPatientsByDay: timeSeries,
      );
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<OperationalReport> getOperationalReport(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('agendamentos')
          .select('status, data_hora')
          .gte('data_hora', range.start.toUtc().toIso8601String())
          .lte('data_hora', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }
      
      final data = await query;

      int concluidos = 0;
      int cancelados = 0;
      int ausentes = 0;
      Map<String, int> countByDay = {};

      for (var row in (data as List?) ?? []) {
        if (row is! Map<String, dynamic>) continue;
        final status = row['status'];
        if (status == 'concluido') concluidos++;
        if (status == 'cancelado') cancelados++;
        if (status == 'ausente') ausentes++;

        final dateStr = row['data_hora'];
        if (dateStr != null) {
          final date = DateTime.parse(dateStr).toLocal();
          final dayKey = DateFormat('yyyy-MM-dd').format(date);
          countByDay[dayKey] = (countByDay[dayKey] ?? 0) + 1;
        }
      }

      final timeSeries = countByDay.entries.map((e) => TimeSeriesData(DateTime.parse(e.key), e.value.toDouble())).toList();
      timeSeries.sort((a, b) => a.date.compareTo(b.date));

      return OperationalReport(
        totalAgendamentos: (data as List).length,
        concluidos: concluidos,
        cancelados: cancelados,
        ausentes: ausentes,
        taxaOcupacao: 0, // Would need metadata about business hours
        appointmentsByDay: timeSeries,
      );
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<List<ProfessionalPerformance>> getProfessionalPerformance(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('agendamentos')
          .select('valor_total, status, profissional:perfis!profissional_id(id, nome_completo)')
          .gte('data_hora', range.start.toUtc().toIso8601String())
          .lte('data_hora', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }
      
      final data = await query;

      Map<String, Map<String, dynamic>> stats = {};

      for (var row in (data as List?) ?? []) {
        if (row is! Map<String, dynamic>) continue;
        final prof = row['profissional'];
        if (prof is! Map<String, dynamic>) continue;
        final profId = prof['id']?.toString();
        final profNome = prof['nome_completo']?.toString() ?? 'Desconhecido';

        if (profId == null) continue;

        if (!stats.containsKey(profId)) {
          stats[profId] = {'id': profId, 'nome': profNome, 'fat': 0.0, 'atend': 0};
        }

        if (row['status'] == 'concluido') {
          stats[profId]!['fat'] += (row['valor_total'] as num?)?.toDouble() ?? 0;
          stats[profId]!['atend'] += 1;
        }
      }

      return stats.values.map((s) => ProfessionalPerformance(
        id: s['id'],
        nome: s['nome'],
        faturamento: s['fat'],
        atendimentos: s['atend'],
        taxaOcupacao: 0,
      )).toList();
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<List<ServicePerformance>> getServicePerformance(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('agendamentos')
          .select('valor_total, status, servicos:servicos!servico_id(id, nome)')
          .gte('data_hora', range.start.toUtc().toIso8601String())
          .lte('data_hora', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }
      
      final data = await query;

      Map<String, Map<String, dynamic>> stats = {};

      for (var row in (data as List?) ?? []) {
        if (row is! Map<String, dynamic>) continue;
        final srv = row['servicos'];
        if (srv is! Map<String, dynamic>) continue;
        final srvId = srv['id']?.toString();
        final srvNome = srv['nome']?.toString() ?? 'Desconhecido';

        if (srvId == null) continue;

        if (!stats.containsKey(srvId)) {
          stats[srvId] = {'id': srvId, 'nome': srvNome, 'count': 0, 'fat': 0.0};
        }

        if (row['status'] == 'concluido') {
          stats[srvId]!['count'] += 1;
          stats[srvId]!['fat'] += (row['valor_total'] as num?)?.toDouble() ?? 0;
        }
      }

      return stats.values.map((s) => ServicePerformance(
        id: s['id'],
        nome: s['nome'],
        count: s['count'],
        totalRevenue: s['fat'],
      )).toList();
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<FinancialStatement> getFinancialStatement(DateTimeRange range, {String? professionalId}) async {
    try {
      final agg = await _aggregateFinancials(range, professionalId: professionalId);

      // Despesas e contas a receber: relatório do profissional NÃO consolida
      // contas da clínica — só o admin vê.
      double totalExpenses = 0;
      double accountsReceivable = 0;
      double accountsPayable = 0;
      Map<String, double> expenseByDay = {};
      Map<String, double> expenseByCat = {};

      if (professionalId == null) {
        // Despesas pagas no período (filtra por data_pagamento, não vencimento)
        final paidExpensesData = await _supabase
            .from('contas')
            .select('valor, data_pagamento, categoria')
            .eq('tipo_conta', 'pagar')
            .eq('status_pagamento', 'pago')
            .gte('data_pagamento', range.start.toUtc().toIso8601String())
            .lte('data_pagamento', range.end.toUtc().toIso8601String());

        for (final row in (paidExpensesData as List?) ?? []) {
          if (row is! Map<String, dynamic>) continue;
          final val = (row['valor'] as num?)?.toDouble() ?? 0;
          totalExpenses += val;
          final dateStr = row['data_pagamento'];
          if (dateStr != null) {
            final date = DateTime.parse(dateStr).toLocal();
            final key = DateFormat('yyyy-MM-dd').format(date);
            expenseByDay[key] = (expenseByDay[key] ?? 0) + val;
          }
          final cat = row['categoria'] ?? 'Outros';
          expenseByCat[cat] = (expenseByCat[cat] ?? 0) + val;
        }

        // Contas a receber pendentes (qualquer vencimento — projeção)
        final receivableData = await _supabase
            .from('contas')
            .select('valor')
            .eq('tipo_conta', 'receber')
            .eq('status_pagamento', 'pendente');

        for (final row in (receivableData as List?) ?? []) {
          if (row is! Map<String, dynamic>) continue;
          accountsReceivable += (row['valor'] as num?)?.toDouble() ?? 0;
        }

        // Contas a pagar pendentes (projeção de saída futura)
        final payableData = await _supabase
            .from('contas')
            .select('valor')
            .eq('tipo_conta', 'pagar')
            .eq('status_pagamento', 'pendente');

        for (final row in (payableData as List?) ?? []) {
          if (row is! Map<String, dynamic>) continue;
          accountsPayable += (row['valor'] as num?)?.toDouble() ?? 0;
        }
      }

      final allDays = {...agg.revenueByDay.keys, ...expenseByDay.keys}.toList()..sort();
      final cashFlow = allDays
          .map((day) => CashFlowData(
                DateTime.parse(day),
                agg.revenueByDay[day] ?? 0,
                expenseByDay[day] ?? 0,
              ))
          .toList();

      return FinancialStatement(
        income: agg.revenue,
        totalDiscounts: agg.discounts,
        expenses: totalExpenses,
        accountsReceivable: accountsReceivable,
        accountsPayable: accountsPayable,
        totalTaxes: agg.taxes,
        totalCommissions: agg.commissions,
        cashFlow: cashFlow,
        expensesByCategory: expenseByCat,
      );
    } catch (e) {
      rethrow;
    }
  }


  @override
  Future<StockReport> getStockReport(DateTimeRange range, {String? professionalId}) async {
    try {
      // 1. Buscar Vendas no período (incluindo comissão persistida)
      var query = _supabase
          .from('vendas_produtos')
          .select('''
            id, quantidade, valor_total, criado_em, 
            valor_comissao_bruta, valor_comissao_liquida, comissao_aplicada,
            produtos(nome), 
            cliente:perfis!cliente_id(nome_completo),
            profissional:perfis!profissional_id(nome_completo)
          ''')
          .gte('criado_em', range.start.toUtc().toIso8601String())
          .lte('criado_em', range.end.toUtc().toIso8601String());
      
      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }
      
      final salesData = await query;

      // 2. Buscar Todos os Produtos para verificar estoque baixo
      final productsData = await _supabase
          .from('produtos')
          .select('nome, estoque_atual, estoque_minimo')
          .eq('ativo', true);

      double totalRevenue = 0;
      double totalCommissions = 0;
      int totalSalesCount = 0;
      List<StockMovementData> movements = [];
      Map<String, double> salesByProduct = {};
      Map<String, double> commissionsByProfessional = {};

      for (var row in (salesData as List?) ?? []) {
        final qty = (row['quantidade'] as num?)?.toInt() ?? 0;
        final val = (row['valor_total'] as num?)?.toDouble() ?? 0.0;
        final prodData = row['produtos'] as Map<String, dynamic>?;
        final prodName = prodData?['nome'] ?? 'Desconhecido';
        
        // Usar valores persistidos
        final rawComm = (row['valor_comissao_bruta'] as num?)?.toDouble() ?? 0.0;
        final netComm = (row['valor_comissao_liquida'] as num?)?.toDouble() ?? 0.0;
        
        final clientName = row['cliente']?['nome_completo'];
        final profName = row['profissional']?['nome_completo'];
        final date = DateTime.parse(row['criado_em']).toLocal();

        totalRevenue += val;
        totalCommissions += netComm; // Mudamos para liquidar no total do relatório de estoque
        totalSalesCount += qty;
        salesByProduct[prodName] = (salesByProduct[prodName] ?? 0) + val;
        
        if (profName != null) {
          commissionsByProfessional[profName] = (commissionsByProfessional[profName] ?? 0) + netComm;
        }

        movements.add(StockMovementData(
          productName: prodName,
          type: 'venda',
          quantity: qty,
          value: val,
          commissionValue: rawComm,
          commissionValueLiquido: netComm,
          date: date,
          clientName: clientName,
          professionalName: profName,
        ));
      }

      // Ordenar movimentos por data decrescente
      movements.sort((a, b) => b.date.compareTo(a.date));

      List<ProductAlert> lowStock = [];
      for (var row in (productsData as List?) ?? []) {
        final atual = (row['estoque_atual'] as num?)?.toInt() ?? 0;
        final min = (row['estoque_minimo'] as num?)?.toInt() ?? 0;
        if (atual <= min) {
          lowStock.add(ProductAlert(
            name: row['nome'],
            currentStock: atual,
            minStock: min,
          ));
        }
      }

      return StockReport(
        totalSalesCount: totalSalesCount,
        totalRevenue: totalRevenue,
        totalCommissions: totalCommissions,
        movements: movements,
        salesByProduct: salesByProduct,
        commissionsByProfessional: commissionsByProfessional,
        lowStockProducts: lowStock,
      );
    } catch (e) {
      debugPrint('Erro getStockReport: $e');
      rethrow;
    }
  }

  @override
  Future<PeakTimeReport> getPeakTimeReport(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('agendamentos')
          .select('data_hora, valor_total, valor_comissao, status, pago')
          .eq('status', 'concluido')
          .eq('pago', true)
          .gte('data_hora', range.start.toIso8601String())
          .lte('data_hora', range.end.toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }

      final res = await query;

      final data = (res as List?) ?? [];

      final Map<int, PeakTimeData> hourlyMap = {};
      final Map<int, PeakTimeData> dailyMap = {};

      final weekDays = ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'];

      for (var row in data) {
        final dt = DateTime.parse(row['data_hora']).toLocal();
        final revenue = (row['valor_total'] as num?)?.toDouble() ?? 0.0;
        final commission = (row['valor_comissao'] as num?)?.toDouble() ?? 0.0;
        final profit = revenue - commission;

        // Horários
        final hour = dt.hour;
        if (!hourlyMap.containsKey(hour)) {
          hourlyMap[hour] = PeakTimeData(
            label: '${hour.toString().padLeft(2, '0')}:00',
            appointmentsCount: 0,
            totalRevenue: 0,
            grossProfit: 0,
          );
        }
        final hData = hourlyMap[hour]!;
        hourlyMap[hour] = PeakTimeData(
          label: hData.label,
          appointmentsCount: hData.appointmentsCount + 1,
          totalRevenue: hData.totalRevenue + revenue,
          grossProfit: hData.grossProfit + profit,
        );

        // Dias (dt.weekday 1-7)
        final day = dt.weekday;
        if (!dailyMap.containsKey(day)) {
          dailyMap[day] = PeakTimeData(
            label: weekDays[day - 1],
            appointmentsCount: 0,
            totalRevenue: 0,
            grossProfit: 0,
          );
        }
        final dData = dailyMap[day]!;
        dailyMap[day] = PeakTimeData(
          label: dData.label,
          appointmentsCount: dData.appointmentsCount + 1,
          totalRevenue: dData.totalRevenue + revenue,
          grossProfit: dData.grossProfit + profit,
        );
      }

      final hourlyList = hourlyMap.values.toList()..sort((a, b) => a.label.compareTo(b.label));
      
      // Criar lista de dias na ordem da semana, preenchendo vazios se necessário
      final List<PeakTimeData> dailyList = [];
      for (int i = 0; i < weekDays.length; i++) {
        final dayIndex = i + 1; // 1 = Monday
        if (dailyMap.containsKey(dayIndex)) {
          dailyList.add(dailyMap[dayIndex]!);
        } else {
          dailyList.add(PeakTimeData(
            label: weekDays[i],
            appointmentsCount: 0,
            totalRevenue: 0,
            grossProfit: 0,
          ));
        }
      }

      return PeakTimeReport(hourlyData: hourlyList, dailyData: dailyList);
    } catch (e) {
      debugPrint('Erro getPeakTimeReport: $e');
      rethrow;
    }
  }

  @override
  Future<List<ProductSale>> getProductSales(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('vendas_produtos')
          .select('''
            id, quantidade, valor_unitario, valor_total, criado_em, forma_pagamento,
            comissao_aplicada, valor_comissao_bruta, valor_comissao_liquida,
            produtos(nome),
            cliente:perfis!cliente_id(nome_completo),
            profissional:perfis!profissional_id(nome_completo)
          ''')
          .gte('criado_em', range.start.toUtc().toIso8601String())
          .lte('criado_em', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }

      final response = await query.order('criado_em', ascending: false);
      final dataList = (response as List?) ?? [];

      return dataList.map((row) {
        final productMap = row['produtos'] as Map<String, dynamic>?;
        final clientMap = row['cliente'] as Map<String, dynamic>?;
        final profMap = row['profissional'] as Map<String, dynamic>?;

        return ProductSale(
          id: row['id']?.toString() ?? '',
          productName: productMap?['nome']?.toString() ?? 'Produto Removido',
          clientName: clientMap?['nome_completo']?.toString() ?? 'Consumidor Final',
          professionalName: profMap?['nome_completo']?.toString() ?? 'Não Vinculado',
          quantity: (row['quantidade'] as num?)?.toInt() ?? 0,
          unitPrice: (row['valor_unitario'] as num?)?.toDouble() ?? 0.0,
          totalPrice: (row['valor_total'] as num?)?.toDouble() ?? 0.0,
          paymentMethod: row['forma_pagamento']?.toString() ?? 'Não Informado',
          comissaoAplicada: (row['comissao_aplicada'] as num?)?.toDouble(),
          valorComissaoBruta: (row['valor_comissao_bruta'] as num?)?.toDouble(),
          valorComissaoLiquida: (row['valor_comissao_liquida'] as num?)?.toDouble(),
          date: DateTime.parse(row['criado_em']).toLocal(),
        );
      }).toList();
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<List<ServiceSale>> getServiceSales(DateTimeRange range, {String? professionalId}) async {
    try {
      var query = _supabase
          .from('agendamentos')
          .select('''
            id, valor_total, data_hora, status, forma_pagamento,
            servicos(nome),
            cliente:perfis!cliente_id(nome_completo),
            profissional:perfis!profissional_id(nome_completo)
          ''')
          .eq('status', 'concluido')
          .gte('data_hora', range.start.toUtc().toIso8601String())
          .lte('data_hora', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        query = query.eq('profissional_id', professionalId);
      }

      final response = await query.order('data_hora', ascending: false);
      final dataList = (response as List?) ?? [];

      return dataList.map((row) {
        final serviceMap = row['servicos'] as Map<String, dynamic>?;
        final clientMap = row['cliente'] as Map<String, dynamic>?;
        final profMap = row['profissional'] as Map<String, dynamic>?;

        return ServiceSale(
          id: row['id']?.toString() ?? '',
          serviceName: serviceMap?['nome']?.toString() ?? 'Serviço Removido',
          clientName: clientMap?['nome_completo']?.toString() ?? 'Consumidor',
          professionalName: profMap?['nome_completo']?.toString() ?? 'Não Vinculado',
          price: (row['valor_total'] as num?)?.toDouble() ?? 0.0,
          status: row['status']?.toString() ?? 'concluido',
          paymentMethod: row['forma_pagamento']?.toString() ?? 'Não Informado',
          date: DateTime.parse(row['data_hora']).toLocal(),
        );
      }).toList();
    } catch (e) {
      rethrow;
    }
  }

  @override
  Future<CommissionReport> getCommissionsReport(DateTimeRange range, {String? professionalId}) async {
    try {
      // 1. Profissionais ativos
      var queryProfs = _supabase
          .from('perfis')
          .select('id, nome_completo, comissao_agendamentos_percentual, comissao_produtos_percentual')
          .eq('tipo', 'profissional')
          .eq('ativo', true);

      if (professionalId != null) {
        queryProfs = queryProfs.eq('id', professionalId);
      }
      final professionalsData = (await queryProfs as List?) ?? [];

      // Index rápido: id -> dados (substitui firstWhere O(n) em loop)
      final profsById = <String, Map<String, dynamic>>{
        for (final p in professionalsData)
          (p as Map<String, dynamic>)['id'].toString(): p
      };

      // 2. Agendamentos concluídos E pagos no período
      var queryAppts = _supabase
          .from('agendamentos')
          .select('valor_total, valor_comissao, forma_pagamento, parcelas, profissional_id, data_hora')
          .eq('status', 'concluido')
          .eq('pago', true)
          .gte('data_hora', range.start.toUtc().toIso8601String())
          .lte('data_hora', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        queryAppts = queryAppts.eq('profissional_id', professionalId);
      }
      final appointmentsData = (await queryAppts as List?) ?? [];

      // 3. Vendas de produtos no período (vendas de produto não são parceladas:
      // tabela `vendas_produtos` não tem coluna `parcelas`).
      var queryProducts = _supabase
          .from('vendas_produtos')
          .select(
            'valor_total, forma_pagamento, profissional_id, criado_em, '
            'valor_comissao_bruta, valor_comissao_liquida',
          )
          .gte('criado_em', range.start.toUtc().toIso8601String())
          .lte('criado_em', range.end.toUtc().toIso8601String());

      if (professionalId != null) {
        queryProducts = queryProducts.eq('profissional_id', professionalId);
      }
      final productSalesData = (await queryProducts as List?) ?? [];

      double getTaxRate(String? forma, int? parcelas) {
        if (forma == 'cartao_debito') return AppConfig.taxaDebito;
        if (forma == 'cartao_credito') {
          return (parcelas ?? 1) > 1 ? AppConfig.taxaCreditoParcelado : AppConfig.taxaCredito;
        }
        if (forma == 'pix') return AppConfig.taxaPix;
        return 0.0;
      }

      double totalCommissionedRevenue = 0;
      double totalCommissionPayout = 0;
      final Map<String, double> payoutsByDay = {};

      // Acumuladores mutáveis por profissional
      final acc = <String, _CommissionAcc>{
        for (final entry in profsById.entries)
          entry.key: _CommissionAcc(
            id: entry.key,
            name: entry.value['nome_completo'] ?? 'Desconhecido',
            percentageDefault:
                (entry.value['comissao_agendamentos_percentual'] as num?)?.toDouble() ?? 0,
          ),
      };

      // 4. Agendamentos: usa valor_comissao PERSISTIDO (mantido coerente
      // pela trigger fn_recalcular_comissao_agendamento). Aqui só descontamos
      // a taxa de cartão para chegar ao valor líquido pago.
      for (final appt in appointmentsData) {
        if (appt is! Map<String, dynamic>) continue;
        final profId = appt['profissional_id']?.toString();
        if (profId == null || !acc.containsKey(profId)) continue;

        final valorTotal = (appt['valor_total'] as num?)?.toDouble() ?? 0.0;
        final commBruta = (appt['valor_comissao'] as num?)?.toDouble() ?? 0.0;
        final parcelas = (appt['parcelas'] as num?)?.toInt() ?? 1;
        final taxRate = getTaxRate(appt['forma_pagamento']?.toString(), parcelas);
        final valorBase = valorTotal * (1 - taxRate / 100);
        final commLiquida = commBruta * (1 - taxRate / 100);

        final a = acc[profId]!;
        a.totalRevenue += valorTotal;
        a.commissionBase += valorBase;
        a.commissionAmount += commLiquida;
        a.commissionAmountBruta += commBruta;
        a.appointmentsCount++;

        totalCommissionedRevenue += valorBase;
        totalCommissionPayout += commLiquida;

        final date = DateTime.parse(appt['data_hora']).toLocal();
        final dayKey = DateFormat('yyyy-MM-dd').format(date);
        payoutsByDay[dayKey] = (payoutsByDay[dayKey] ?? 0) + commLiquida;
      }

      // 5. Vendas de produtos: usam valor_comissao_liquida persistido.
      for (final sale in productSalesData) {
        if (sale is! Map<String, dynamic>) continue;
        final profId = sale['profissional_id']?.toString();
        if (profId == null || !acc.containsKey(profId)) continue;

        final valorTotal = (sale['valor_total'] as num?)?.toDouble() ?? 0.0;
        final commLiquida = (sale['valor_comissao_liquida'] as num?)?.toDouble() ?? 0.0;
        final commBruta = (sale['valor_comissao_bruta'] as num?)?.toDouble() ?? commLiquida;
        final taxRate = getTaxRate(sale['forma_pagamento']?.toString(), 1);
        final valorBase = valorTotal * (1 - taxRate / 100);

        final a = acc[profId]!;
        a.totalRevenue += valorTotal;
        a.commissionBase += valorBase;
        a.commissionAmount += commLiquida;
        a.commissionAmountBruta += commBruta;
        a.productsCount++;

        totalCommissionedRevenue += valorBase;
        totalCommissionPayout += commLiquida;

        final date = DateTime.parse(sale['criado_em']).toLocal();
        final dayKey = DateFormat('yyyy-MM-dd').format(date);
        payoutsByDay[dayKey] = (payoutsByDay[dayKey] ?? 0) + commLiquida;
      }

      final timeSeries = payoutsByDay.entries
          .map((e) => TimeSeriesData(DateTime.parse(e.key), e.value))
          .toList()
        ..sort((a, b) => a.date.compareTo(b.date));

      return CommissionReport(
        totalCommissionedRevenue: totalCommissionedRevenue,
        totalCommissionPayout: totalCommissionPayout,
        professionals: acc.values.map((a) => a.toReport()).toList(),
        payoutsByDay: timeSeries,
      );
    } catch (e) {
      debugPrint('Erro getCommissionsReport: $e');
      rethrow;
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getProfessionals() async {
    try {
      final response = await _supabase.from('perfis').select('id, nome_completo').eq('tipo', 'profissional').eq('ativo', true).order('nome_completo');
      return (response as List).map((e) => e as Map<String, dynamic>).toList();
    } catch (e) {
      rethrow;
    }
  }
}

