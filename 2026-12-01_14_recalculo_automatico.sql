-- =====================================================================
-- Migração 2026-12-01 · 14 — Mudou a Tabela, a comissão recalcula sozinha
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
--  • Cada nota de liquidados guarda os itens resumidos em "itens_det":
--    [grupo, código do produto, % de desconto, valor recebido].
--  • pct_tabela(): mesma regra da tela (produto > grupo > regra geral 00000;
--    desconto negativo = sem desconto; acima da última faixa = 0).
--  • recalcular_comissoes(): recalcula todos os meses EM ABERTO pela Tabela
--    atual (mês fechado não muda). A tela chama ao salvar a Tabela.
--  • A regra da meta (migração 13) e os ajustes manuais continuam valendo.
-- =====================================================================

alter table public.vendas_notas add column if not exists itens_det jsonb;

create or replace function public.pct_tabela(p_grupo text, p_produto text, p_desc numeric)
returns numeric language sql stable set search_path = public as $$
  with d as (select greatest(coalesce(p_desc, 0), 0) as v),
  validas as (
    select * from public.comissao_faixas
     where subgrupo is null and coalesce(tipo, 'D') <> 'M' and desconto_de <= desconto_ate),
  g as (
    select case when exists (select 1 from validas where produto is null and grupo = p_grupo) then p_grupo else '00000' end as grupo),
  cand as (
    select f.pct, 1 as prio, f.desconto_ate - f.desconto_de as larg
      from validas f, d
     where f.produto is not null and split_part(f.produto, ' ', 1) = trim(coalesce(p_produto, ''))
       and d.v between f.desconto_de - 0.000001 and f.desconto_ate + 0.000001
    union all
    select f.pct, 2, f.desconto_ate - f.desconto_de
      from validas f, d, g
     where f.produto is null and f.grupo = g.grupo
       and d.v between f.desconto_de - 0.000001 and f.desconto_ate + 0.000001)
  select pct from cand order by prio, larg limit 1
$$;

create or replace function public._recalcula_mes(p_mes date)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.mes_aberto(p_mes) then return; end if;
  update public.vendas_notas v
     set comissao = coalesce((select round(sum((it->>3)::numeric * coalesce(public.pct_tabela(it->>0, it->>1, (it->>2)::numeric), 0) / 100), 2)
                                from jsonb_array_elements(v.itens_det) it), 0)
   where v.mes = p_mes and v.tipo = 'liquidado' and v.itens_det is not null;
  perform public._atualiza_liquidado(p_mes);
end $$;
revoke execute on function public._recalcula_mes(date) from public, anon, authenticated;

-- Chamada pela tela depois de salvar a Tabela: recalcula todos os meses em aberto
create or replace function public.recalcular_comissoes()
returns int language plpgsql security definer set search_path = public as $$
declare m date; n int := 0;
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  for m in select distinct mes from public.vendas_notas where tipo = 'liquidado' and itens_det is not null loop
    if public.mes_aberto(m) then perform public._recalcula_mes(m); n := n + 1; end if;
  end loop;
  if n > 0 then insert into public.alteracoes (autor, descricao) values (auth.uid(), format('Comissões recalculadas pela Tabela (%s mês(es) em aberto)', n)); end if;
  return n;
end $$;
revoke execute on function public.recalcular_comissoes() from public, anon;
grant execute on function public.recalcular_comissoes() to authenticated;

-- Importação grava os itens
create or replace function public._gravar_notas(p_tipo text, p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare n int; subst int; t numeric;
begin
  if p_tipo not in ('faturado', 'liquidado') then raise exception 'TIPO_INVALIDO'; end if;
  if not public.mes_aberto(p_mes) then raise exception 'MES_FECHADO'; end if;
  if p_mes <> date_trunc('month', p_mes)::date then raise exception 'MES_INVALIDO'; end if;
  if exists (select 1 from jsonb_array_elements(p_notas) e
              where not exists (select 1 from public.orix_vendedores o where o.codigo = e->>'codigo')) then
    raise exception 'VENDEDOR_SEM_VINCULO';
  end if;

  if p_periodo = to_char(p_mes, 'DD/MM/YYYY') || ' a ' || to_char((p_mes + interval '1 month - 1 day')::date, 'DD/MM/YYYY') then
    delete from public.vendas_notas
     where unidade = p_unidade and mes = p_mes and tipo = p_tipo and nota like 'RESUMO (%';
  end if;

  with novas as (
    select distinct e->>'codigo' as codigo, coalesce(e->>'especie', '') as esp, coalesce(e->>'serie', '') as ser,
           e->>'nota' as nota, coalesce((e->>'devolucao')::boolean, false) as dev
      from jsonb_array_elements(p_notas) e)
  delete from public.vendas_notas v using novas x
   where v.unidade = p_unidade and v.mes = p_mes and v.tipo = p_tipo
     and v.codigo = x.codigo and coalesce(v.especie, '') = x.esp and coalesce(v.serie, '') = x.ser
     and v.nota = x.nota and v.devolucao = x.dev;
  get diagnostics subst = row_count;

  insert into public.vendas_notas (tipo, unidade, mes, codigo, especie, serie, nota, data, vencimento, cliente, valor, devolucao, comissao, comissao_orix, itens, itens_det)
  select p_tipo, p_unidade, p_mes, e->>'codigo', e->>'especie', e->>'serie', e->>'nota',
         (e->>'data')::date, (e->>'vencimento')::date, e->>'cliente',
         (e->>'valor')::numeric, coalesce((e->>'devolucao')::boolean, false),
         coalesce((e->>'comissao')::numeric, 0), coalesce((e->>'comissao_orix')::numeric, (e->>'comissao')::numeric, 0),
         coalesce((e->>'itens')::int, 1), e->'det'
  from jsonb_array_elements(p_notas) e;
  get diagnostics n = row_count;
  select coalesce(sum((e->>'valor')::numeric), 0) into t from jsonb_array_elements(p_notas) e;

  insert into public.importacoes (tipo, unidade, mes, arquivo, periodo, notas, total) values (p_tipo, p_unidade, p_mes, p_arquivo, p_periodo, n, t);
  insert into public.alteracoes (autor, descricao)
    values (auth.uid(), format('Importação do Órix (%s) · %s · %s · %s: %s notas (%s novas, %s substituídas), total do arquivo %s',
                               case p_tipo when 'liquidado' then 'liquidados' else 'faturamento' end, p_unidade, to_char(p_mes, 'MM/YYYY'),
                               coalesce(p_periodo, ''), n, n - subst, subst, t));

  if p_tipo = 'faturado' then
    insert into public.lancamentos (pessoa, mes, vendido)
    select o.pessoa, p_mes, sum(v.valor)
      from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
     where v.mes = p_mes and v.tipo = 'faturado'
     group by o.pessoa
    on conflict (pessoa, mes) do update set vendido = excluded.vendido;
  else
    perform public._atualiza_liquidado(p_mes);
  end if;
  return n;
end $$;
revoke execute on function public._gravar_notas(text, text, date, text, text, jsonb) from public, anon, authenticated;

-- Tela desatualizada (sem os itens) não importa liquidados
create or replace function public.importar_liquidados(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  if jsonb_array_length(p_notas) > 0 and not (p_notas->0 ? 'det') then
    raise exception 'VERSAO_ANTIGA: atualize a página (Ctrl+Shift+R ou ⌘+Shift+R) e importe de novo';
  end if;
  return public._gravar_notas('liquidado', p_unidade, p_mes, p_arquivo, p_periodo, p_notas);
end $$;
revoke execute on function public.importar_liquidados(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_liquidados(text, date, text, text, jsonb) to authenticated;
