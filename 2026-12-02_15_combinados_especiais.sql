-- =====================================================================
-- Migração 2026-12-02 · 15 — Combinados especiais por pessoa
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Combinados fora da Tabela, por pessoa e produto, sobre os LIQUIDADOS do mês:
--   tipo 'por_unidade' → R$ valor × quantidade do item
--   tipo 'percentual'  → valor% × valor recebido do item
--   unidade            → só itens daquela loja (vazio = as duas lojas)
-- Vale para o item vendido por QUALQUER vendedor (quem vendeu continua com a
-- comissão normal da Tabela). Não depende da meta.
--   comissao = (meta batida ? Tabela : 0) + combinado especial + ajuste manual
--
-- Combinado da Dara (veterinária, Pouso Alto) — definido pelo Matheus:
--   • Vacina Viratec V10 importada (13383): R$ 5 por unidade, só Pouso Alto
--   • Consulta veterinária (07463) e Medicamento consulta (11908): 70%, as duas lojas
-- Os itens de liquidados guardam a quantidade em itens_det[4] (importação nova).
-- =====================================================================

create table if not exists public.comissao_especial (
  id        bigserial primary key,
  pessoa    uuid not null references public.pessoas(id) on delete cascade,
  produto   text not null,                         -- código do produto no Órix
  descricao text,
  unidade   text references public.unidades(id),   -- null = as duas lojas
  tipo      text not null check (tipo in ('por_unidade', 'percentual')),
  valor     numeric(12,4) not null,
  ativo     boolean not null default true,
  criado_em timestamptz not null default now()
);
create index if not exists comissao_especial_pessoa_idx on public.comissao_especial (pessoa);
alter table public.comissao_especial enable row level security;
drop policy if exists ce_admin on public.comissao_especial;
create policy ce_admin on public.comissao_especial for all to authenticated using (public.eh_admin()) with check (public.eh_admin());
revoke all on public.comissao_especial from anon;
grant select, insert, update, delete on public.comissao_especial to authenticated;

insert into public.comissao_especial (pessoa, produto, descricao, unidade, tipo, valor)
select p.id, x.produto, x.descricao, x.unidade, x.tipo, x.valor
  from public.pessoas p
  cross join (values ('13383', 'Vacina Viratec V10 importada — R$ 5 por unidade (só Pouso Alto)', 'pa', 'por_unidade', 5),
                     ('07463', 'Consulta veterinária — 70% (as duas lojas)', null, 'percentual', 70),
                     ('11908', 'Medicamento consulta — 70% (as duas lojas)', null, 'percentual', 70)) as x(produto, descricao, unidade, tipo, valor)
 where p.nome = 'Dara' and p.unidade = 'pa'
   and not exists (select 1 from public.comissao_especial e where e.pessoa = p.id and e.produto = x.produto);

alter table public.lancamentos add column if not exists comissao_especial numeric(14,2);

-- comissão final = base (Tabela se bateu a meta) + combinado especial + ajuste
create or replace function public.lanc_ajuste()
returns trigger language plpgsql set search_path = public as $$
declare base numeric;
begin
  if new.comissao_calc is null and new.comissao_especial is null then return new; end if;
  base := case when new.meta is not null and coalesce(new.vendido, 0) < new.meta then 0 else coalesce(new.comissao_calc, 0) end
          + coalesce(new.comissao_especial, 0);
  if tg_op = 'UPDATE'
     and new.comissao is distinct from old.comissao
     and new.comissao_calc is not distinct from old.comissao_calc
     and new.comissao_especial is not distinct from old.comissao_especial
     and new.meta is not distinct from old.meta
     and new.vendido is not distinct from old.vendido then
    new.ajuste_comissao := nullif(round(coalesce(new.comissao, 0) - base, 2), 0);
    if new.ajuste_comissao is null then new.ajuste_motivo := null; end if;
  else
    new.comissao := round(base + coalesce(new.ajuste_comissao, 0), 2);
  end if;
  return new;
end $$;
revoke execute on function public.lanc_ajuste() from public, anon, authenticated;

create or replace function public._atualiza_liquidado(p_mes date)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.lancamentos set comissao_especial = null where mes = p_mes and comissao_especial is not null;

  with base as (
    select o.pessoa, sum(v.valor) as liq, round(sum(v.comissao), 2) as calc, round(sum(v.comissao_orix), 2) as orix
      from public.vendas_notas v join public.orix_vendedores o on o.codigo = v.codigo and o.tipo = 'pessoa'
     where v.mes = p_mes and v.tipo = 'liquidado'
     group by o.pessoa),
  esp as (
    select e.pessoa,
           round(sum(case when e.tipo = 'por_unidade' then coalesce((it->>4)::numeric, 0) * e.valor
                          else (it->>3)::numeric * e.valor / 100 end), 2) as v
      from public.comissao_especial e
      join public.vendas_notas n on n.mes = p_mes and n.tipo = 'liquidado' and n.itens_det is not null
                                and (e.unidade is null or n.unidade = e.unidade)
      cross join lateral jsonb_array_elements(n.itens_det) it
     where e.ativo and it->>1 = e.produto
     group by e.pessoa)
  insert into public.lancamentos (pessoa, mes, liquidado, comissao_calc, comissao_orix, comissao_especial)
  select coalesce(b.pessoa, e.pessoa), p_mes, b.liq, coalesce(b.calc, 0), b.orix, e.v
    from base b full join esp e on e.pessoa = b.pessoa
  on conflict (pessoa, mes) do update
     set liquidado = excluded.liquidado, comissao_calc = excluded.comissao_calc,
         comissao_orix = excluded.comissao_orix, comissao_especial = excluded.comissao_especial;
end $$;
revoke execute on function public._atualiza_liquidado(date) from public, anon, authenticated;

-- importação nova manda a quantidade (5º campo de cada item)
create or replace function public.importar_liquidados(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  if jsonb_array_length(p_notas) > 0 and not (p_notas->0 ? 'det' and jsonb_array_length(p_notas->0->'det'->0) >= 5) then
    raise exception 'VERSAO_ANTIGA: atualize a página (Ctrl+Shift+R ou ⌘+Shift+R) e importe de novo';
  end if;
  return public._gravar_notas('liquidado', p_unidade, p_mes, p_arquivo, p_periodo, p_notas);
end $$;
revoke execute on function public.importar_liquidados(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_liquidados(text, date, text, text, jsonb) to authenticated;
