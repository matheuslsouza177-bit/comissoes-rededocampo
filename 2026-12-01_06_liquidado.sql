-- =====================================================================
-- Migração 2026-12-01 · 06 — Faturamento × Liquidado
-- Não apaga nenhum dado existente. Pode rodar mais de uma vez sem problema.
--
-- Regras (definidas pelo Matheus):
--  • FATURAMENTO (o que já existia) = tudo o que foi vendido no mês.
--    Continua valendo para metas, % da meta, ranking e "bateu a meta da loja".
--  • LIQUIDADO = o que foi RECEBIDO no mês (relatório do Órix filtrado por
--    liquidação). A COMISSÃO é calculada só sobre o liquidado:
--      - comissão do vendedor = "Vlr.Comissão" do relatório de liquidados
--        (soma das duas lojas);
--      - comissão geral = % × liquidado da unidade, se a unidade bateu a meta
--        da loja (meta medida no faturamento). Sem liquidado importado = 0.
-- =====================================================================

alter table public.vendas_notas add column if not exists tipo text not null default 'faturado';
alter table public.importacoes  add column if not exists tipo text not null default 'faturado';
do $$ begin
  alter table public.vendas_notas add constraint vendas_notas_tipo_chk check (tipo in ('faturado', 'liquidado'));
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.importacoes add constraint importacoes_tipo_chk check (tipo in ('faturado', 'liquidado'));
exception when duplicate_object then null; end $$;
alter table public.lancamentos add column if not exists liquidado numeric(14,2);

drop index if exists public.vendas_notas_mes_idx;
create index if not exists vendas_notas_mes_tipo_idx on public.vendas_notas (mes, tipo, unidade, codigo);

-- Núcleo da importação (sem checagem de admin; só as funções públicas abaixo chamam).
create or replace function public._gravar_notas(p_tipo text, p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare n int; t numeric;
begin
  if p_tipo not in ('faturado', 'liquidado') then raise exception 'TIPO_INVALIDO'; end if;
  if not public.mes_aberto(p_mes) then raise exception 'MES_FECHADO'; end if;
  if p_mes <> date_trunc('month', p_mes)::date then raise exception 'MES_INVALIDO'; end if;
  if exists (select 1 from jsonb_array_elements(p_notas) e
              where not exists (select 1 from public.orix_vendedores o where o.codigo = e->>'codigo')) then
    raise exception 'VENDEDOR_SEM_VINCULO';
  end if;

  delete from public.vendas_notas where unidade = p_unidade and mes = p_mes and tipo = p_tipo;
  insert into public.vendas_notas (tipo, unidade, mes, codigo, especie, serie, nota, data, vencimento, cliente, valor, devolucao, comissao, itens)
  select p_tipo, p_unidade, p_mes, e->>'codigo', e->>'especie', e->>'serie', e->>'nota',
         (e->>'data')::date, (e->>'vencimento')::date, e->>'cliente',
         (e->>'valor')::numeric, coalesce((e->>'devolucao')::boolean, false),
         coalesce((e->>'comissao')::numeric, 0), coalesce((e->>'itens')::int, 1)
  from jsonb_array_elements(p_notas) e;
  get diagnostics n = row_count;
  select coalesce(sum(valor), 0) into t from public.vendas_notas where unidade = p_unidade and mes = p_mes and tipo = p_tipo;

  insert into public.importacoes (tipo, unidade, mes, arquivo, periodo, notas, total) values (p_tipo, p_unidade, p_mes, p_arquivo, p_periodo, n, t);
  insert into public.alteracoes (autor, descricao)
    values (auth.uid(), format('Importação do Órix (%s) · %s · %s: %s notas, total %s',
                               case p_tipo when 'liquidado' then 'liquidados' else 'faturamento' end, p_unidade, to_char(p_mes, 'MM/YYYY'), n, t));

  if p_tipo = 'faturado' then
    -- vendido = faturamento do vendedor nas lojas já importadas (base das metas)
    insert into public.lancamentos (pessoa, mes, vendido)
    select o.pessoa, p_mes, sum(v.valor)
      from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
     where v.mes = p_mes and v.tipo = 'faturado'
     group by o.pessoa
    on conflict (pessoa, mes) do update set vendido = excluded.vendido;
  else
    -- liquidado e comissão = só o que foi recebido no mês (soma das lojas importadas)
    insert into public.lancamentos (pessoa, mes, liquidado, comissao)
    select o.pessoa, p_mes, sum(v.valor), round(sum(v.comissao), 2)
      from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
     where v.mes = p_mes and v.tipo = 'liquidado'
     group by o.pessoa
    on conflict (pessoa, mes) do update set liquidado = excluded.liquidado, comissao = excluded.comissao;
  end if;
  return n;
end $$;
revoke execute on function public._gravar_notas(text, text, date, text, text, jsonb) from public, anon, authenticated;

create or replace function public.importar_vendas(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  return public._gravar_notas('faturado', p_unidade, p_mes, p_arquivo, p_periodo, p_notas);
end $$;
revoke execute on function public.importar_vendas(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_vendas(text, date, text, text, jsonb) to authenticated;

create or replace function public.importar_liquidados(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  return public._gravar_notas('liquidado', p_unidade, p_mes, p_arquivo, p_periodo, p_notas);
end $$;
revoke execute on function public.importar_liquidados(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_liquidados(text, date, text, text, jsonb) to authenticated;

-- Aba Vendas: escolhe faturamento ou liquidados
drop function if exists public.vendas_resumo(date);
create or replace function public.vendas_resumo(p_mes date, p_tipo text default 'faturado')
returns table (unidade text, codigo text, nome text, tipo text, pessoa uuid, notas bigint, vendas numeric, devolucoes numeric, liquido numeric, comissao numeric)
language sql stable security definer set search_path = public as $$
  select v.unidade, v.codigo, coalesce(o.nome, v.codigo), coalesce(o.tipo, 'pessoa'), o.pessoa,
         count(*) filter (where not v.devolucao),
         coalesce(sum(v.valor) filter (where not v.devolucao), 0),
         coalesce(sum(v.valor) filter (where v.devolucao), 0),
         sum(v.valor), sum(v.comissao)
    from public.vendas_notas v left join public.orix_vendedores o on o.codigo = v.codigo
   where v.mes = p_mes and v.tipo = p_tipo and public.eh_admin()
   group by v.unidade, v.codigo, o.nome, o.tipo, o.pessoa
   order by v.unidade, sum(v.valor) desc
$$;
revoke execute on function public.vendas_resumo(date, text) from public, anon;
grant execute on function public.vendas_resumo(date, text) to authenticated;

-- Total da loja: vendido (faturamento, para a meta) + liquidado (base da comissão geral)
drop function if exists public.comissao_geral(date);
drop function if exists public.resumo_unidades(date);
create function public.resumo_unidades(p_mes date)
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
  select id, nome, vend, meta, ml, (ml is not null and vend >= ml), liq
    from base
   where auth.uid() is not null
     and (public.eh_financeiro() or exists (select 1 from public.pessoas me where me.auth_id = auth.uid() and me.pct_geral > 0 and me.ativo))
   order by id
$$;
revoke execute on function public.resumo_unidades(date) from public, anon;
grant execute on function public.resumo_unidades(date) to authenticated;

create function public.comissao_geral(p_mes date)
returns table (pessoa uuid, nome text, base text, pct numeric, vendido_base numeric, meta_loja numeric, bateu boolean, valor numeric, liquidado_base numeric)
language sql stable security definer set search_path = public as $$
  with r as (select * from public.resumo_unidades(p_mes))
  select p.id, p.nome, p.base_geral, p.pct_geral, r.vendido, r.meta_loja, r.bateu,
         case when r.bateu then round(coalesce(r.liquidado, 0) * p.pct_geral / 100, 2) else 0 end,
         r.liquidado
  from public.pessoas p
  join r on r.unidade = p.base_geral
  where p.pct_geral is not null and p.pct_geral > 0 and p.ativo
    and (public.eh_financeiro() or p.id = public.minha_pessoa())
    and (p.inicio is null or p.inicio <= (p_mes + interval '1 month - 1 day')::date)
    and (public.eh_admin() or public.mes_visivel(p_mes))
  order by p.nome
$$;
revoke execute on function public.comissao_geral(date) from public, anon;
grant execute on function public.comissao_geral(date) to authenticated;
