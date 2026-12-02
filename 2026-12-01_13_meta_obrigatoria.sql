-- =====================================================================
-- Migração 2026-12-01 · 13 — Sem meta batida, sem comissão
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Regra (definida pelo Matheus): o vendedor só recebe comissão se o FATURADO
-- do mês (vendido) alcançar a META do mês. Não bateu = comissão zero.
--   base     = comissão pela Tabela (comissao_calc), ou 0 se não bateu a meta
--   comissao = base + ajuste manual (o ajuste continua valendo, para exceções)
-- Vendedor sem meta lançada no mês: recebe normalmente (não dá para comparar).
-- Recalcula sozinho quando muda a meta, o faturado ou a comissão da Tabela.
-- =====================================================================

create or replace function public.lanc_ajuste()
returns trigger language plpgsql set search_path = public as $$
declare base numeric;
begin
  if new.comissao_calc is null then return new; end if;   -- mês sem cálculo pela Tabela: valor digitado
  base := case when new.meta is not null and coalesce(new.vendido, 0) < new.meta then 0 else new.comissao_calc end;
  if tg_op = 'UPDATE'
     and new.comissao is distinct from old.comissao
     and new.comissao_calc is not distinct from old.comissao_calc
     and new.meta is not distinct from old.meta
     and new.vendido is not distinct from old.vendido then
    -- o administrador digitou outro valor: a diferença vira ajuste
    new.ajuste_comissao := nullif(round(coalesce(new.comissao, 0) - base, 2), 0);
    if new.ajuste_comissao is null then new.ajuste_motivo := null; end if;
  else
    new.comissao := round(base + coalesce(new.ajuste_comissao, 0), 2);
  end if;
  return new;
end $$;
revoke execute on function public.lanc_ajuste() from public, anon, authenticated;
drop trigger if exists lanc_ajuste on public.lancamentos;
create trigger lanc_ajuste before insert or update on public.lancamentos
  for each row execute function public.lanc_ajuste();

-- Importação dos liquidados: grava o cálculo da Tabela; a comissão final sai do gatilho acima
create or replace function public._atualiza_liquidado(p_mes date)
returns void language sql security definer set search_path = public as $$
  insert into public.lancamentos (pessoa, mes, liquidado, comissao_calc, comissao_orix)
  select o.pessoa, p_mes, sum(v.valor), round(sum(v.comissao), 2), round(sum(v.comissao_orix), 2)
    from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
   where v.mes = p_mes and v.tipo = 'liquidado'
   group by o.pessoa
  on conflict (pessoa, mes) do update
     set liquidado = excluded.liquidado, comissao_calc = excluded.comissao_calc, comissao_orix = excluded.comissao_orix
$$;
revoke execute on function public._atualiza_liquidado(date) from public, anon, authenticated;

-- aplica a regra nos meses já calculados pela Tabela
update public.lancamentos set comissao_calc = comissao_calc where comissao_calc is not null;
