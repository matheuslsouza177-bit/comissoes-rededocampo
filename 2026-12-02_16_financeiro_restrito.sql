-- =====================================================================
-- Migração 2026-12-02 · 16 — Financeiro vê só o que precisa para pagar
-- Não apaga nenhum dado.
--
-- Regra (definida pelo Matheus): o financeiro NÃO vê o cadastro da equipe
-- (e-mail, celular, nascimento…) nem a meta/vendido dos outros. Vê só, nos
-- meses fechados, nome, loja e valor a pagar de cada um — e os próprios dados.
--  • pessoas:      cada um lê só o próprio cadastro; o administrador lê todos.
--  • lancamentos:  cada um lê só os próprios; o administrador lê todos.
--  • pagar_mes():  lista de pagamento (nome, loja, tipo, valor) para o financeiro
--                  (só mês fechado) e para o administrador.
--  • resumo_unidades: soma das metas dos vendedores só para o administrador.
-- =====================================================================

drop policy if exists pessoas_ler on public.pessoas;
create policy pessoas_ler on public.pessoas for select to authenticated
  using (auth_id = (select auth.uid()) or public.eh_admin());

drop policy if exists lanc_ler on public.lancamentos;
create policy lanc_ler on public.lancamentos for select to authenticated
  using (public.eh_admin() or (public.mes_visivel(mes) and pessoa = public.minha_pessoa()));

create or replace function public.pagar_mes(p_mes date)
returns table (pessoa uuid, nome text, unidade text, tipo text, descricao text, valor numeric)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.eh_admin() or (public.eh_financeiro() and not public.mes_aberto(p_mes) and public.mes_visivel(p_mes))) then
    return;
  end if;
  return query
    select p.id, p.nome, p.unidade, 'venda'::text, 'Vendas'::text, l.comissao
      from public.lancamentos l join public.pessoas p on p.id = l.pessoa
     where l.mes = p_mes and l.comissao > 0 and p.is_vendedor and not p.sem_comissao
    union all
    select g.pessoa, g.nome, g.base, 'geral'::text, 'Comissão geral · ' || replace(g.pct::text, '.', ',') || '%', g.valor
      from public.comissao_geral(p_mes) g
     where g.valor > 0;
end $$;
revoke execute on function public.pagar_mes(date) from public, anon;
grant execute on function public.pagar_mes(date) to authenticated;

create or replace function public.resumo_unidades(p_mes date)
returns table (unidade text, nome text, vendido numeric, meta_vendedores numeric, meta_loja numeric, bateu boolean, liquidado numeric)
language sql stable security definer set search_path = public as $$
  with man as (
    select p.unidade, sum(l.vendido) as vend, sum(l.meta) as meta
      from public.pessoas p join public.lancamentos l on l.pessoa = p.id and l.mes = p_mes
     group by p.unidade),
  imp as (
    select v.unidade, v.tipo, sum(v.valor) as total
      from public.vendas_notas v left join public.orix_vendedores o on o.codigo = v.codigo
     where v.mes = p_mes and coalesce(o.tipo, 'pessoa') <> 'ignorar'
     group by v.unidade, v.tipo),
  base as (
    select u.id, u.nome,
           case when exists (select 1 from public.importacoes i where i.unidade = u.id and i.mes = p_mes and i.tipo = 'faturado')
                then coalesce(f.total, 0) else coalesce(man.vend, 0) end as vend,
           case when exists (select 1 from public.importacoes i where i.unidade = u.id and i.mes = p_mes and i.tipo = 'liquidado')
                then coalesce(lq.total, 0) end as liq,
           coalesce(man.meta, 0) as meta, ml.valor as ml
      from public.unidades u
      left join man on man.unidade = u.id
      left join imp f  on f.unidade = u.id and f.tipo = 'faturado'
      left join imp lq on lq.unidade = u.id and lq.tipo = 'liquidado'
      left join public.metas_loja ml on ml.unidade = u.id and ml.mes = p_mes)
  select id, nome, vend, case when public.eh_admin() then meta end, ml, (ml is not null and vend >= ml), liq
    from base
   where auth.uid() is not null
     and (public.eh_financeiro() or exists (select 1 from public.pessoas me where me.auth_id = auth.uid() and me.pct_geral > 0 and me.ativo))
   order by id
$$;
