-- ============================================================================
-- Fix: gen_salt / crypt vivem em `extensions` schema no Supabase.
-- A migration de search_path da Fase 1 (search_path_security_definer) restringiu
-- o search_path para apenas `public` em todas as funções SECURITY DEFINER —
-- o que quebrou `registrar_usuario_admin` e `registrar_profissional_v2`,
-- ambas usam pgcrypto (`crypt(p_password, gen_salt('bf'))`).
--
-- Sintoma: PostgrestException 42883
--   "function gen_salt(unknown) does not exist"
--   ao tentar criar admin/profissional pelo app.
--
-- Solução: incluir `extensions` no search_path dessas duas funções específicas.
-- As demais funções `SECURITY DEFINER` continuam com `search_path = public`
-- (não usam nada de schemas externos).
-- ============================================================================

DO $migration$
DECLARE
  r RECORD;
BEGIN
  FOR r IN
    SELECT n.nspname,
           p.proname,
           pg_get_function_identity_arguments(p.oid) AS args
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.proname IN ('registrar_usuario_admin', 'registrar_profissional_v2')
  LOOP
    EXECUTE format(
      'ALTER FUNCTION %I.%I(%s) SET search_path = public, extensions',
      r.nspname, r.proname, r.args
    );
    RAISE NOTICE 'search_path atualizado: %.%(%)', r.nspname, r.proname, r.args;
  END LOOP;
END
$migration$;
