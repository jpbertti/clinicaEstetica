-- ============================================================================
-- Persistir o tipo de desconto escolhido (% ou R$) em agendamentos.
--
-- Hoje só salvamos `desconto_valor` em reais — o toggle %/R$ é só de input
-- e o tipo escolhido pelo usuário é perdido. Resultado: ao reabrir um
-- agendamento com desconto já aplicado, o dialog sempre mostra em % mesmo
-- que o operador tenha digitado em R$.
--
-- Solução: nova coluna `desconto_tipo` com valores 'percentual' ou 'reais'.
-- Default 'percentual' (compatível com comportamento atual para registros
-- antigos sem o campo).
-- ============================================================================

ALTER TABLE public.agendamentos
  ADD COLUMN IF NOT EXISTS desconto_tipo TEXT
    CHECK (desconto_tipo IN ('percentual', 'reais'));

COMMENT ON COLUMN public.agendamentos.desconto_tipo IS
  'Tipo do input do desconto escolhido pelo operador: ''percentual'' ou ''reais''. NULL = legado (assume ''percentual'').';