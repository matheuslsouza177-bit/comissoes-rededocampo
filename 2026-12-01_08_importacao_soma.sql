-- =====================================================================
-- Migração 2026-12-01 · 08 — Importação que soma (não apaga o mês)
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Antes: importar uma loja/mês APAGAVA todas as notas daquele mês e gravava
-- só as do arquivo (importar o dia 30 apagava do 1 ao 29).
-- Agora:
--  • nota que ainda não existe  → é ACRESCENTADA;
--  • nota que já existe (mesma loja, mês, vendedor, espécie, série, número e
--    venda/devolução) → é SUBSTITUÍDA pela do arquivo (não duplica);
--  • notas que não estão no arquivo → FICAM como estão.
--  • Liquidados: as linhas-resumo de novembro ("RESUMO (...)", lançadas sem
--    as notas) são trocadas pelas notas de verdade quando chegar o arquivo
--    do mês inteiro (01 a 30/31).
-- =====================================================================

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

  -- linhas-resumo antigas (sem notas) saem quando chega o arquivo do MÊS INTEIRO
  if p_periodo = to_char(p_mes, 'DD/MM/YYYY') || ' a ' || to_char((p_mes + interval '1 month - 1 day')::date, 'DD/MM/YYYY') then
    delete from public.vendas_notas
     where unidade = p_unidade and mes = p_mes and tipo = p_tipo and nota like 'RESUMO (%';
  end if;

  -- substitui só as notas que vieram no arquivo
  with novas as (
    select distinct e->>'codigo' as codigo, coalesce(e->>'especie', '') as esp, coalesce(e->>'serie', '') as ser,
           e->>'nota' as nota, coalesce((e->>'devolucao')::boolean, false) as dev
      from jsonb_array_elements(p_notas) e)
  delete from public.vendas_notas v using novas x
   where v.unidade = p_unidade and v.mes = p_mes and v.tipo = p_tipo
     and v.codigo = x.codigo and coalesce(v.especie, '') = x.esp and coalesce(v.serie, '') = x.ser
     and v.nota = x.nota and v.devolucao = x.dev;
  get diagnostics subst = row_count;

  insert into public.vendas_notas (tipo, unidade, mes, codigo, especie, serie, nota, data, vencimento, cliente, valor, devolucao, comissao, itens)
  select p_tipo, p_unidade, p_mes, e->>'codigo', e->>'especie', e->>'serie', e->>'nota',
         (e->>'data')::date, (e->>'vencimento')::date, e->>'cliente',
         (e->>'valor')::numeric, coalesce((e->>'devolucao')::boolean, false),
         coalesce((e->>'comissao')::numeric, 0), coalesce((e->>'itens')::int, 1)
  from jsonb_array_elements(p_notas) e;
  get diagnostics n = row_count;
  select coalesce(sum((e->>'valor')::numeric), 0) into t from jsonb_array_elements(p_notas) e;  -- total do arquivo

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
