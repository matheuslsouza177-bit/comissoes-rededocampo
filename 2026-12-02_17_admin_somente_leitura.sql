-- =====================================================================
-- Migração 2026-12-02 · 17 — Perfil "Administrador · somente leitura"
-- Não apaga nenhum dado.
--
-- Pedido do Matheus (para o Jayme): ver TUDO o que o administrador vê, sem
-- conseguir editar nada.
--  • pessoas.is_leitura = true liga o perfil.
--  • eh_leitor() = administrador OU somente leitura. Todas as LEITURAS que eram
--    só do administrador passam a aceitar eh_leitor(); todas as GRAVAÇÕES
--    continuam exigindo eh_admin() (o somente leitura não é admin).
-- =====================================================================

alter table public.pessoas add column if not exists is_leitura boolean not null default false;

create or replace function public.eh_leitor()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin or is_leitura from public.pessoas where auth_id = auth.uid() and ativo), false)
$$;
revoke execute on function public.eh_leitor() from public, anon;
grant execute on function public.eh_leitor() to authenticated, service_role;

-- 1) Políticas de LEITURA: eh_admin() → eh_leitor()
do $$
declare r record;
begin
  for r in select tablename, policyname, qual from pg_policies
            where schemaname = 'public' and cmd = 'SELECT' and qual like '%eh_admin()%' loop
    execute format('alter policy %I on public.%I using (%s)', r.policyname, r.tablename, replace(r.qual, 'eh_admin()', 'eh_leitor()'));
  end loop;
end $$;

-- 2) Tabelas com política única "ALL" do admin: leitura separada para o leitor
drop policy if exists cf_ler on public.comissao_faixas;
create policy cf_ler on public.comissao_faixas for select to authenticated using (public.eh_leitor());
drop policy if exists cg_ler on public.comissao_grupos;
create policy cg_ler on public.comissao_grupos for select to authenticated using (public.eh_leitor());
drop policy if exists ce_ler on public.comissao_especial;
create policy ce_ler on public.comissao_especial for select to authenticated using (public.eh_leitor());
drop policy if exists orix_ler on public.orix_vendedores;
create policy orix_ler on public.orix_vendedores for select to authenticated using (public.eh_leitor());

-- 3) Funções de LEITURA: eh_admin() → eh_leitor() (gravações não mudam)
do $$
declare f text; def text;
begin
  foreach f in array array['public.avisos_leitura()', 'public.comissao_geral(date)', 'public.pagar_mes(date)',
                           'public.resumo_unidades(date)', 'public.vendas_resumo(date, text)'] loop
    def := pg_get_functiondef(f::regprocedure);
    def := replace(def, 'eh_admin()', 'eh_leitor()');
    -- quem vê tudo também vê a comissão geral de todos e o total das lojas
    def := replace(def, 'public.eh_financeiro() or p.id = public.minha_pessoa()', 'public.eh_financeiro() or public.eh_leitor() or p.id = public.minha_pessoa()');
    def := replace(def, '(public.eh_financeiro() or exists', '(public.eh_financeiro() or public.eh_leitor() or exists');
    execute def;
  end loop;
end $$;
