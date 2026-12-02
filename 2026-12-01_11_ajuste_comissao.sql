-- =====================================================================
-- Migração 2026-12-01 · 11 — Correção manual da comissão vira AJUSTE
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Antes: corrigir a comissão em "Lançar" e depois importar os liquidados de
-- novo apagava a correção.
-- Agora:
--  • comissao_calc  = o que a Tabela de comissão calculou;
--  • ajuste_comissao = a diferença que o administrador digitou (+ ou −),
--    com o motivo em ajuste_motivo;
--  • comissao = comissao_calc + ajuste_comissao  (é o que é pago).
--  • Importar de novo recalcula comissao_calc e MANTÉM o ajuste.
--  • Basta digitar o valor certo na tela: o banco calcula o ajuste sozinho.
-- =====================================================================

alter table public.lancamentos
  add column if not exists comissao_calc   numeric(14,2),
  add column if not exists ajuste_comissao numeric(14,2),
  add column if not exists ajuste_motivo   text;

update public.lancamentos set comissao_calc = comissao where liquidado is not null and comissao_calc is null;

-- Ao digitar a comissão (sem reimportar), guarda a diferença como ajuste
create or replace function public.lanc_ajuste()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.comissao_calc is not null
     and new.comissao_calc is not distinct from old.comissao_calc
     and new.comissao is distinct from old.comissao then
    new.ajuste_comissao := nullif(round(coalesce(new.comissao, 0) - new.comissao_calc, 2), 0);
    if new.ajuste_comissao is null then new.ajuste_motivo := null; end if;
  end if;
  return new;
end $$;
revoke execute on function public.lanc_ajuste() from public, anon, authenticated;
drop trigger if exists lanc_ajuste on public.lancamentos;
create trigger lanc_ajuste before update on public.lancamentos
  for each row execute function public.lanc_ajuste();

-- Importação dos liquidados: recalcula pela Tabela e mantém o ajuste
create or replace function public._atualiza_liquidado(p_mes date)
returns void language sql security definer set search_path = public as $$
  insert into public.lancamentos (pessoa, mes, liquidado, comissao_calc, comissao, comissao_orix)
  select o.pessoa, p_mes, sum(v.valor), round(sum(v.comissao), 2), round(sum(v.comissao), 2), round(sum(v.comissao_orix), 2)
    from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
   where v.mes = p_mes and v.tipo = 'liquidado'
   group by o.pessoa
  on conflict (pessoa, mes) do update
     set liquidado     = excluded.liquidado,
         comissao_calc = excluded.comissao_calc,
         comissao      = excluded.comissao_calc + coalesce(public.lancamentos.ajuste_comissao, 0),
         comissao_orix = excluded.comissao_orix
$$;
revoke execute on function public._atualiza_liquidado(date) from public, anon, authenticated;
