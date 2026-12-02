-- =====================================================================
-- Migração 2026-12-02 · 18 — Formas de pagamento por nota
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Relatório do Órix com a coluna CONDICAOPAGAMENTO (uma linha por item; cada
-- nota tem uma forma só). Guardamos uma linha por nota: forma e valor da nota.
-- Formas: Pix, Dinheiro (A VISTA), Débito, Crédito, A prazo (outras: o nome).
-- Importar de novo substitui só as notas do arquivo (não apaga as outras).
-- Só para conferência: não muda vendido, meta nem comissão.
-- =====================================================================

create table if not exists public.vendas_pagto (
  id        bigserial primary key,
  unidade   text not null references public.unidades(id),
  mes       date not null,
  data      date not null,
  especie   text not null default '',
  serie     text not null default '',
  nota      text not null,
  codigo    text,                       -- vendedor no Órix
  forma     text not null,
  condicao  text,                       -- texto original do Órix
  valor     numeric(14,2) not null,
  unique (unidade, especie, serie, nota)
);
create index if not exists vendas_pagto_mes_idx on public.vendas_pagto (mes, unidade, codigo);
alter table public.vendas_pagto enable row level security;
drop policy if exists vp_ler on public.vendas_pagto;
create policy vp_ler on public.vendas_pagto for select to authenticated using (public.eh_leitor());
revoke all on public.vendas_pagto from anon;
grant select on public.vendas_pagto to authenticated;

create or replace function public.importar_pagamentos(p_unidade text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  insert into public.vendas_pagto (unidade, mes, data, especie, serie, nota, codigo, forma, condicao, valor)
  select p_unidade, date_trunc('month', (e->>'data')::date)::date, (e->>'data')::date,
         coalesce(e->>'especie', ''), coalesce(e->>'serie', ''), e->>'nota', e->>'codigo', e->>'forma', e->>'condicao', (e->>'valor')::numeric
    from jsonb_array_elements(p_notas) e
  on conflict (unidade, especie, serie, nota) do update
     set mes = excluded.mes, data = excluded.data, codigo = excluded.codigo, forma = excluded.forma,
         condicao = excluded.condicao, valor = excluded.valor;
  get diagnostics n = row_count;
  insert into public.alteracoes (autor, descricao)
    values (auth.uid(), format('Importação de formas de pagamento · %s: %s notas', p_unidade, n));
  return n;
end $$;
revoke execute on function public.importar_pagamentos(text, jsonb) from public, anon;
grant execute on function public.importar_pagamentos(text, jsonb) to authenticated;
