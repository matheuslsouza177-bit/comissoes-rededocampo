-- =====================================================================
-- Migração 2026-11-29 · 02 — Código de convite no "Primeiro acesso"
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Por quê: antes, bastava saber o e-mail de alguém da equipe que ainda não
-- criou a senha para criar a conta no lugar dele. Agora o primeiro acesso
-- exige também um código secreto de 8 letras/números, que só o administrador
-- vê e manda junto com o convite. O código vale uma vez só.
-- Quem já tem conta não muda nada.
-- =====================================================================

-- 1) Tabela dos códigos (só o administrador enxerga)
create table if not exists public.convites (
  pessoa    uuid primary key references public.pessoas(id) on delete cascade,
  codigo    text not null,
  criado_em timestamptz not null default now()
);
alter table public.convites enable row level security;
drop policy if exists convites_admin on public.convites;
create policy convites_admin on public.convites for select to authenticated using (public.eh_admin());
revoke all on public.convites from anon, authenticated;
grant select on public.convites to authenticated;

-- 2) Gera um código aleatório seguro (sem letras que confundem: sem I, O, 0, 1)
create or replace function public.gera_codigo() returns text
language plpgsql volatile security definer set search_path = public, extensions as $$
declare b bytea := gen_random_bytes(8); a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; r text := '';
begin
  for i in 0..7 loop r := r || substr(a, 1 + (get_byte(b, i) % 32), 1); end loop;
  return r;
end $$;
revoke execute on function public.gera_codigo() from public, anon, authenticated;

-- 3) O administrador pode gerar um código novo (ex.: a pessoa perdeu o convite)
create or replace function public.novo_convite(p_pessoa uuid) returns text
language plpgsql volatile security definer set search_path = public as $$
declare c text;
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  if exists (select 1 from public.pessoas where id = p_pessoa and auth_id is not null) then raise exception 'JA_TEM_CONTA'; end if;
  c := public.gera_codigo();
  insert into public.convites (pessoa, codigo) values (p_pessoa, c)
    on conflict (pessoa) do update set codigo = excluded.codigo, criado_em = now();
  return c;
end $$;
revoke execute on function public.novo_convite(uuid) from public, anon;
grant execute on function public.novo_convite(uuid) to authenticated;

-- 4) Toda pessoa nova cadastrada já ganha um código
create or replace function public.cria_convite() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.auth_id is null then
    insert into public.convites (pessoa, codigo) values (new.id, public.gera_codigo()) on conflict (pessoa) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists trg_cria_convite on public.pessoas;
create trigger trg_cria_convite after insert on public.pessoas
  for each row execute function public.cria_convite();

-- Quem já está cadastrado e ainda não criou a senha ganha um código agora
insert into public.convites (pessoa, codigo)
  select id, public.gera_codigo() from public.pessoas where auth_id is null
  on conflict (pessoa) do nothing;

-- 5) Criar conta agora exige e-mail cadastrado + código certo. O código é apagado depois de usado.
create or replace function public.vincular_login()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_pessoa uuid;
        v_cod text := upper(regexp_replace(coalesce(new.raw_user_meta_data->>'codigo', ''), '[^A-Za-z0-9]', '', 'g'));
begin
  select p.id into v_pessoa
    from public.pessoas p join public.convites c on c.pessoa = p.id
   where p.email = lower(new.email) and p.auth_id is null and p.ativo and c.codigo = v_cod;
  if v_pessoa is null then
    raise exception 'CONVITE_INVALIDO';
  end if;
  update public.pessoas set auth_id = new.id where id = v_pessoa;
  delete from public.convites where pessoa = v_pessoa;
  return new;
end $$;
