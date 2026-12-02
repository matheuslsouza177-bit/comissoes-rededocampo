-- =====================================================================
-- Migração 2026-12-01 · 10 — Comissão calculada pela Tabela do sistema
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Regra (definida pelo Matheus): a comissão dos liquidados passa a ser
-- calculada pela TABELA DE COMISSÃO do sistema, item a item:
--   comissão = valor recebido do item × % da faixa (grupo do produto + desconto).
-- O valor que o Órix calculou continua guardado em "comissao_orix", só para
-- comparar. O cálculo é feito na tela de importação (mesma regra da Tabela).
-- =====================================================================

alter table public.vendas_notas add column if not exists comissao_orix numeric(14,2) not null default 0;
alter table public.lancamentos  add column if not exists comissao_orix numeric(14,2);

-- o que já estava gravado veio do Órix: guarda como "comissão do Órix"
update public.vendas_notas set comissao_orix = comissao where tipo = 'liquidado' and comissao_orix = 0 and comissao <> 0;
update public.lancamentos  set comissao_orix = comissao where liquidado is not null and comissao_orix is null;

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

  insert into public.vendas_notas (tipo, unidade, mes, codigo, especie, serie, nota, data, vencimento, cliente, valor, devolucao, comissao, comissao_orix, itens)
  select p_tipo, p_unidade, p_mes, e->>'codigo', e->>'especie', e->>'serie', e->>'nota',
         (e->>'data')::date, (e->>'vencimento')::date, e->>'cliente',
         (e->>'valor')::numeric, coalesce((e->>'devolucao')::boolean, false),
         coalesce((e->>'comissao')::numeric, 0), coalesce((e->>'comissao_orix')::numeric, (e->>'comissao')::numeric, 0),
         coalesce((e->>'itens')::int, 1)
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

-- liquidado + comissão (Tabela) + comissão do Órix de cada vendedor, somando as lojas
create or replace function public._atualiza_liquidado(p_mes date)
returns void language sql security definer set search_path = public as $$
  insert into public.lancamentos (pessoa, mes, liquidado, comissao, comissao_orix)
  select o.pessoa, p_mes, sum(v.valor), round(sum(v.comissao), 2), round(sum(v.comissao_orix), 2)
    from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
   where v.mes = p_mes and v.tipo = 'liquidado'
   group by o.pessoa
  on conflict (pessoa, mes) do update
     set liquidado = excluded.liquidado, comissao = excluded.comissao, comissao_orix = excluded.comissao_orix
$$;
revoke execute on function public._atualiza_liquidado(date) from public, anon, authenticated;

-- Aba Vendas: também a comissão do Órix
drop function if exists public.vendas_resumo(date, text);
create function public.vendas_resumo(p_mes date, p_tipo text default 'faturado')
returns table (unidade text, codigo text, nome text, tipo text, pessoa uuid, notas bigint, vendas numeric, devolucoes numeric, liquido numeric, comissao numeric, comissao_orix numeric)
language sql stable security definer set search_path = public as $$
  select v.unidade, v.codigo, coalesce(o.nome, v.codigo), coalesce(o.tipo, 'pessoa'), o.pessoa,
         count(*) filter (where not v.devolucao),
         coalesce(sum(v.valor) filter (where not v.devolucao), 0),
         coalesce(sum(v.valor) filter (where v.devolucao), 0),
         sum(v.valor), sum(v.comissao), sum(v.comissao_orix)
    from public.vendas_notas v left join public.orix_vendedores o on o.codigo = v.codigo
   where v.mes = p_mes and v.tipo = p_tipo and public.eh_admin()
   group by v.unidade, v.codigo, o.nome, o.tipo, o.pessoa
   order by v.unidade, sum(v.valor) desc
$$;
revoke execute on function public.vendas_resumo(date, text) from public, anon;
grant execute on function public.vendas_resumo(date, text) to authenticated;
