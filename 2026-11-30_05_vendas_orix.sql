-- =====================================================================
-- Migração 2026-11-30 · 05 — Importação do Órix e aba Vendas
-- Não apaga nenhum dado existente. Pode rodar mais de uma vez sem problema.
--
-- Regras (definidas pelo Matheus):
--  • Cada loja importa o próprio relatório do Órix ("Gerar Planilha").
--  • VENDIDO do vendedor = tudo o que ele vendeu (nas duas lojas) − devoluções.
--  • TOTAL DA LOJA = tudo o que foi vendido NAQUELA loja (vendedores de qualquer
--    unidade + balcão) − devoluções. Mês sem importação: cálculo antigo
--    (soma dos lançamentos dos vendedores da unidade).
--  • Comissão: só é preenchida quando vier diferente de zero (o Órix só calcula
--    depois de fechar o mês lá).
--  • As notas (com nome de cliente) só o administrador vê.
-- =====================================================================

-- 1) Vínculo entre o código do vendedor no Órix e a pessoa do sistema
create table if not exists public.orix_vendedores (
  codigo text primary key,                 -- ex.: '00039'
  nome   text not null,                    -- como vem no Órix
  tipo   text not null default 'pessoa' check (tipo in ('pessoa', 'loja', 'ignorar')),
  pessoa uuid references public.pessoas(id) on delete set null,
  check (tipo <> 'pessoa' or pessoa is not null)
);
-- tipo 'loja'    = conta só no total da loja (ex.: 00001 Própria Empresa - Balcão)
-- tipo 'ignorar' = não conta em nada (só aparece na aba Vendas)

-- 2) Cada importação feita (fica registrado quem, quando, qual arquivo e período)
create table if not exists public.importacoes (
  id        bigserial primary key,
  unidade   text not null references public.unidades(id),
  mes       date not null,
  arquivo   text,
  periodo   text,                          -- ex.: '01/11/2026 a 29/11/2026'
  notas     int not null default 0,
  total     numeric(14,2) not null default 0,
  em        timestamptz not null default now(),
  autor     uuid default public.minha_pessoa()
);

-- 3) Notas importadas (uma linha por nota e vendedor)
create table if not exists public.vendas_notas (
  id         bigserial primary key,
  unidade    text not null references public.unidades(id),
  mes        date not null,
  codigo     text not null,                -- código do vendedor no Órix
  especie    text,
  serie      text,
  nota       text not null,
  data       date,
  vencimento date,
  cliente    text,
  valor      numeric(14,2) not null,       -- negativo = devolução
  devolucao  boolean not null default false,
  comissao   numeric(14,2) not null default 0,
  itens      int not null default 1
);
create index if not exists vendas_notas_mes_idx on public.vendas_notas (mes, unidade, codigo);

alter table public.orix_vendedores enable row level security;
alter table public.importacoes     enable row level security;
alter table public.vendas_notas    enable row level security;
drop policy if exists orix_admin on public.orix_vendedores;
create policy orix_admin on public.orix_vendedores for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
drop policy if exists imp_admin on public.importacoes;
create policy imp_admin on public.importacoes for select to authenticated using (public.eh_admin());
drop policy if exists notas_admin on public.vendas_notas;
create policy notas_admin on public.vendas_notas for select to authenticated using (public.eh_admin());
revoke all on public.orix_vendedores, public.importacoes, public.vendas_notas from anon;
grant select, insert, update, delete on public.orix_vendedores to authenticated;
grant select on public.importacoes, public.vendas_notas to authenticated;

-- 4) Importar: troca as notas daquela loja/mês e recalcula o vendido dos vendedores.
--    Tudo numa operação só: ou grava tudo, ou nada.
create or replace function public.importar_vendas(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare n int; t numeric;
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  if not public.mes_aberto(p_mes) then raise exception 'MES_FECHADO'; end if;
  if p_mes <> date_trunc('month', p_mes)::date then raise exception 'MES_INVALIDO'; end if;
  if exists (select 1 from jsonb_array_elements(p_notas) e
              where not exists (select 1 from public.orix_vendedores o where o.codigo = e->>'codigo')) then
    raise exception 'VENDEDOR_SEM_VINCULO';
  end if;

  delete from public.vendas_notas where unidade = p_unidade and mes = p_mes;
  insert into public.vendas_notas (unidade, mes, codigo, especie, serie, nota, data, vencimento, cliente, valor, devolucao, comissao, itens)
  select p_unidade, p_mes, e->>'codigo', e->>'especie', e->>'serie', e->>'nota',
         (e->>'data')::date, (e->>'vencimento')::date, e->>'cliente',
         (e->>'valor')::numeric, coalesce((e->>'devolucao')::boolean, false),
         coalesce((e->>'comissao')::numeric, 0), coalesce((e->>'itens')::int, 1)
  from jsonb_array_elements(p_notas) e;
  get diagnostics n = row_count;
  select coalesce(sum(valor), 0) into t from public.vendas_notas where unidade = p_unidade and mes = p_mes;

  insert into public.importacoes (unidade, mes, arquivo, periodo, notas, total) values (p_unidade, p_mes, p_arquivo, p_periodo, n, t);
  insert into public.alteracoes (autor, descricao)
    values (auth.uid(), format('Importação do Órix · %s · %s: %s notas, total %s', p_unidade, to_char(p_mes, 'MM/YYYY'), n, t));

  -- vendido de cada vendedor = soma das notas dele nas lojas já importadas;
  -- comissão só entra quando o Órix já calculou (≠ 0)
  insert into public.lancamentos (pessoa, mes, vendido, comissao)
  select o.pessoa, p_mes, sum(v.valor), nullif(sum(v.comissao), 0)
    from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
   where v.mes = p_mes
   group by o.pessoa
  on conflict (pessoa, mes) do update
     set vendido  = excluded.vendido,
         comissao = coalesce(excluded.comissao, public.lancamentos.comissao);
  return n;
end $$;
revoke execute on function public.importar_vendas(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_vendas(text, date, text, text, jsonb) to authenticated;

-- 5) Totais por vendedor e loja num mês (para a aba Vendas)
create or replace function public.vendas_resumo(p_mes date)
returns table (unidade text, codigo text, nome text, tipo text, pessoa uuid, notas bigint, vendas numeric, devolucoes numeric, liquido numeric, comissao numeric)
language sql stable security definer set search_path = public as $$
  select v.unidade, v.codigo, coalesce(o.nome, v.codigo), coalesce(o.tipo, 'pessoa'), o.pessoa,
         count(*) filter (where not v.devolucao),
         coalesce(sum(v.valor) filter (where not v.devolucao), 0),
         coalesce(sum(v.valor) filter (where v.devolucao), 0),
         sum(v.valor), sum(v.comissao)
    from public.vendas_notas v left join public.orix_vendedores o on o.codigo = v.codigo
   where v.mes = p_mes and public.eh_admin()
   group by v.unidade, v.codigo, o.nome, o.tipo, o.pessoa
   order by v.unidade, sum(v.valor) desc
$$;
revoke execute on function public.vendas_resumo(date) from public, anon;
grant execute on function public.vendas_resumo(date) to authenticated;

-- 6) Total da loja: com importação, vem das notas da loja; sem importação, cálculo antigo
create or replace function public.resumo_unidades(p_mes date)
returns table (unidade text, nome text, vendido numeric, meta_vendedores numeric, meta_loja numeric, bateu boolean)
language sql stable security definer set search_path = public as $$
  with man as (
    select p.unidade, sum(l.vendido) as vend, sum(l.meta) as meta
      from public.pessoas p join public.lancamentos l on l.pessoa = p.id and l.mes = p_mes
     group by p.unidade),
  imp as (
    select v.unidade, sum(v.valor) as vend
      from public.vendas_notas v left join public.orix_vendedores o on o.codigo = v.codigo
     where v.mes = p_mes and coalesce(o.tipo, 'pessoa') <> 'ignorar'
       and exists (select 1 from public.importacoes i where i.unidade = v.unidade and i.mes = p_mes)
     group by v.unidade),
  base as (
    select u.id, u.nome,
           case when exists (select 1 from public.importacoes i where i.unidade = u.id and i.mes = p_mes)
                then coalesce(imp.vend, 0) else coalesce(man.vend, 0) end as vend,
           coalesce(man.meta, 0) as meta, ml.valor as ml
      from public.unidades u
      left join man on man.unidade = u.id
      left join imp on imp.unidade = u.id
      left join public.metas_loja ml on ml.unidade = u.id and ml.mes = p_mes)
  select id, nome, vend, meta, ml, (ml is not null and vend >= ml)
    from base
   where auth.uid() is not null
     and (public.eh_financeiro() or exists (select 1 from public.pessoas me where me.auth_id = auth.uid() and me.pct_geral > 0 and me.ativo))
   order by id
$$;
