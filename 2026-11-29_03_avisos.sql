-- =====================================================================
-- Migração 2026-11-29 · 03 — Avisos
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- O administrador publica um aviso para: todos, um perfil (vendedores,
-- financeiro, comissão geral) ou uma unidade. Pode fixar no topo até uma data.
-- Cada pessoa só vê os avisos que são para ela. O administrador vê
-- "lido por X de Y" e quem já leu.
-- =====================================================================

create table if not exists public.avisos (
  id         bigserial primary key,
  titulo     text not null check (length(trim(titulo)) between 1 and 120),
  mensagem   text not null check (length(mensagem) <= 4000),
  destino    text not null default 'todos' check (destino in ('todos', 'perfil', 'unidade')),
  alvo       text,  -- perfil: 'vendedor' | 'financeiro' | 'geral'   ·   unidade: id da unidade ('ita', 'pa')
  fixado_ate date,  -- fica fixado no topo do painel até esta data (inclusive)
  ativo      boolean not null default true,  -- false = arquivado
  autor      uuid references public.pessoas(id) default public.minha_pessoa(),
  criado_em  timestamptz not null default now(),
  check ((destino = 'todos' and alvo is null)
      or (destino = 'perfil' and alvo in ('vendedor', 'financeiro', 'geral'))
      or (destino = 'unidade' and alvo is not null))
);

create table if not exists public.avisos_lidos (
  aviso   bigint not null references public.avisos(id) on delete cascade,
  pessoa  uuid   not null references public.pessoas(id) on delete cascade,
  lido_em timestamptz not null default now(),
  primary key (aviso, pessoa)
);

-- A pessoa X é destinatária do aviso?
create or replace function public.eh_para(p_destino text, p_alvo text, p_pessoa uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select p.ativo and case p_destino
      when 'todos'   then true
      when 'unidade' then p.unidade = p_alvo
      when 'perfil'  then case p_alvo when 'vendedor' then p.is_vendedor
                                      when 'financeiro' then p.is_financeiro
                                      when 'geral' then coalesce(p.pct_geral, 0) > 0
                                      else false end
      else false end
    from public.pessoas p where p.id = p_pessoa), false)
$$;

-- "Lido por X de Y" (só o administrador). Quem publicou não entra na conta.
create or replace function public.avisos_leitura()
returns table (aviso bigint, lidos bigint, total bigint)
language sql stable security definer set search_path = public as $$
  select a.id,
         (select count(*) from public.avisos_lidos l
            where l.aviso = a.id and l.pessoa is distinct from a.autor and public.eh_para(a.destino, a.alvo, l.pessoa)),
         (select count(*) from public.pessoas p
            where p.id is distinct from a.autor and public.eh_para(a.destino, a.alvo, p.id))
  from public.avisos a
  where public.eh_admin()
$$;

alter table public.avisos       enable row level security;
alter table public.avisos_lidos enable row level security;

drop policy if exists avisos_ler on public.avisos;
create policy avisos_ler on public.avisos for select to authenticated
  using (public.eh_admin() or (ativo and public.eh_para(destino, alvo, public.minha_pessoa())));
drop policy if exists avisos_ins on public.avisos;
create policy avisos_ins on public.avisos for insert to authenticated with check (public.eh_admin());
drop policy if exists avisos_upd on public.avisos;
create policy avisos_upd on public.avisos for update to authenticated using (public.eh_admin()) with check (public.eh_admin());

drop policy if exists lidos_ler on public.avisos_lidos;
create policy lidos_ler on public.avisos_lidos for select to authenticated
  using (pessoa = public.minha_pessoa() or public.eh_admin());
drop policy if exists lidos_ins on public.avisos_lidos;
create policy lidos_ins on public.avisos_lidos for insert to authenticated
  with check (pessoa = public.minha_pessoa()
              and exists (select 1 from public.avisos a where a.id = aviso and a.ativo and public.eh_para(a.destino, a.alvo, pessoa)));

revoke all on public.avisos, public.avisos_lidos from anon;
grant select, insert, update on public.avisos to authenticated;
grant select, insert on public.avisos_lidos to authenticated;
grant usage on sequence public.avisos_id_seq to authenticated;
revoke execute on function public.avisos_leitura() from public, anon;
grant execute on function public.avisos_leitura() to authenticated;
revoke execute on function public.eh_para(text, text, uuid) from anon;
grant execute on function public.eh_para(text, text, uuid) to authenticated;
