-- =====================================================================
-- Rede do Campo · Sistema de Comissões — banco de dados (versão 1)
-- Cole este arquivo inteiro no Supabase: SQL Editor → New query → Run.
-- =====================================================================

-- >>> RESET (versão 2): apaga as tabelas da versão 1, que ainda estão vazias.
--     Só rode este arquivo assim enquanto não houver lançamentos de verdade.
drop table if exists public.alteracoes, public.pagamentos, public.lancamentos, public.metas_loja, public.meses, public.pessoas cascade;

-- ---------- Unidades ----------
create table if not exists public.unidades (
  id   text primary key,
  nome text not null
);
insert into public.unidades (id, nome) values
  ('ita', 'Matriz · Itanhandu'),
  ('pa',  'Filial · Pouso Alto')
on conflict (id) do nothing;

-- ---------- Pessoas (cadastradas pelo administrador; a conta é ligada pelo e-mail) ----------
create table if not exists public.pessoas (
  id            uuid primary key default gen_random_uuid(),
  auth_id       uuid unique references auth.users(id) on delete set null,
  nome          text not null,
  email         text not null unique check (email = lower(email)),
  unidade       text references public.unidades(id),
  is_admin      boolean not null default false,
  is_vendedor   boolean not null default false,
  is_financeiro boolean not null default false,
  pct_geral     numeric(7,4),            -- ex.: 0.03 = 0,03%
  base_geral    text references public.unidades(id),
  inicio        date,
  ativo         boolean not null default true,
  criado_em     timestamptz not null default now()
);

-- Quando alguém cria a conta, liga ao cadastro feito pelo administrador.
-- E-mail que o administrador não cadastrou não consegue criar conta.
create or replace function public.vincular_login()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.pessoas set auth_id = new.id where email = lower(new.email) and auth_id is null;
  if not found then
    raise exception 'EMAIL_NAO_CADASTRADO';
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.vincular_login();

drop function if exists public.nova_pessoa();

-- Se a conta já existir (criada antes no painel do Supabase), liga na hora do cadastro
create or replace function public.ligar_conta_existente()
returns trigger language plpgsql security definer set search_path = public, auth as $$
begin
  new.email := lower(trim(new.email));
  if new.auth_id is null then
    select u.id into new.auth_id from auth.users u where lower(u.email) = new.email limit 1;
  end if;
  return new;
end $$;

drop trigger if exists trg_ligar_conta on public.pessoas;
create trigger trg_ligar_conta before insert on public.pessoas
  for each row execute function public.ligar_conta_existente();

-- ---------- Meses (aberto / fechado) ----------
create table if not exists public.meses (
  mes        date primary key,           -- sempre o dia 1 do mês
  status     text not null default 'aberto' check (status in ('aberto', 'fechado')),
  prazo      date,                       -- prazo de pagamento (5º dia útil, editável)
  fechado_em timestamptz,
  versao     int not null default 1      -- sobe a cada reabertura (versão corrigida)
);

-- ---------- Meta da loja por unidade e mês (comissão geral) ----------
create table if not exists public.metas_loja (
  unidade text not null references public.unidades(id),
  mes     date not null,
  valor   numeric(14,2) not null check (valor >= 0),
  primary key (unidade, mes)
);

-- ---------- Lançamentos mensais dos vendedores ----------
create table if not exists public.lancamentos (
  pessoa        uuid not null references public.pessoas(id) on delete cascade,
  mes           date not null,
  meta          numeric(14,2) check (meta >= 0),
  vendido       numeric(14,2) check (vendido >= 0),
  comissao      numeric(14,2) check (comissao >= 0),
  atualizado_em timestamptz not null default now(),
  primary key (pessoa, mes)
);

-- ---------- Pagamentos (marcados pelo financeiro) ----------
create table if not exists public.pagamentos (
  pessoa  uuid not null references public.pessoas(id) on delete cascade,
  mes     date not null,
  tipo    text not null check (tipo in ('venda', 'geral')),
  pago    boolean not null default false,
  pago_em timestamptz,
  pago_por uuid references public.pessoas(id),
  primary key (pessoa, mes, tipo)
);

-- ---------- Registro de alterações ----------
create table if not exists public.alteracoes (
  id        bigserial primary key,
  em        timestamptz not null default now(),
  autor     uuid,
  descricao text not null
);

-- =====================================================================
-- Funções de apoio
-- =====================================================================
create or replace function public.minha_pessoa() returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.pessoas where auth_id = auth.uid() and ativo
$$;

create or replace function public.eh_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin from public.pessoas where auth_id = auth.uid() and ativo), false)
$$;

create or replace function public.eh_financeiro() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_financeiro or is_admin from public.pessoas where auth_id = auth.uid() and ativo), false)
$$;

create or replace function public.mes_aberto(p_mes date) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select status = 'aberto' from public.meses where mes = p_mes), true)
$$;

-- Resumo por unidade (qualquer pessoa logada pode ver: precisa para a comissão geral)
create or replace function public.resumo_unidades(p_mes date)
returns table (unidade text, nome text, vendido numeric, meta_vendedores numeric, meta_loja numeric, bateu boolean)
language sql stable security definer set search_path = public as $$
  select u.id, u.nome,
         coalesce(sum(l.vendido), 0),
         coalesce(sum(l.meta), 0),
         ml.valor,
         (ml.valor is not null and coalesce(sum(l.vendido), 0) >= ml.valor)
  from public.unidades u
  left join public.pessoas p on p.unidade = u.id
  left join public.lancamentos l on l.pessoa = p.id and l.mes = p_mes
  left join public.metas_loja ml on ml.unidade = u.id and ml.mes = p_mes
  where auth.uid() is not null
    and (public.eh_financeiro() or exists (select 1 from public.pessoas me where me.auth_id = auth.uid() and me.pct_geral > 0 and me.ativo))
  group by u.id, u.nome, ml.valor
  order by u.id
$$;

-- Comissão geral calculada (admin/financeiro veem todos; cada um vê a sua)
create or replace function public.comissao_geral(p_mes date)
returns table (pessoa uuid, nome text, base text, pct numeric, vendido_base numeric, meta_loja numeric, bateu boolean, valor numeric)
language sql stable security definer set search_path = public as $$
  with r as (select * from public.resumo_unidades(p_mes))
  select p.id, p.nome, p.base_geral, p.pct_geral, r.vendido, r.meta_loja, r.bateu,
         case when r.bateu then round(r.vendido * p.pct_geral / 100, 2) else 0 end
  from public.pessoas p
  join r on r.unidade = p.base_geral
  where p.pct_geral is not null and p.pct_geral > 0 and p.ativo
    and (public.eh_financeiro() or p.id = public.minha_pessoa())
    and (p.inicio is null or p.inicio <= (p_mes + interval '1 month - 1 day')::date)
  order by p.nome
$$;

-- =====================================================================
-- Auditoria de alterações nos lançamentos
-- =====================================================================
create or replace function public.audita_lancamento()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text;
begin
  select nome into n from public.pessoas where id = coalesce(new.pessoa, old.pessoa);
  if tg_op = 'UPDATE' and (old.vendido is distinct from new.vendido or old.comissao is distinct from new.comissao or old.meta is distinct from new.meta) then
    insert into public.alteracoes (autor, descricao) values (auth.uid(),
      format('%s (%s): meta %s → %s · vendido %s → %s · comissão %s → %s', n, to_char(new.mes, 'MM/YYYY'),
             old.meta, new.meta, old.vendido, new.vendido, old.comissao, new.comissao));
  elsif tg_op = 'DELETE' then
    insert into public.alteracoes (autor, descricao) values (auth.uid(), format('%s (%s): lançamento apagado', n, to_char(old.mes, 'MM/YYYY')));
  end if;
  if tg_op = 'UPDATE' then new.atualizado_em := now(); return new; end if;
  return old;
end $$;

drop trigger if exists trg_audita_lancamento on public.lancamentos;
create trigger trg_audita_lancamento before update or delete on public.lancamentos
  for each row execute function public.audita_lancamento();

create or replace function public.audita_mes()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and old.status is distinct from new.status then
    if new.status = 'aberto' then new.versao := old.versao + 1; new.fechado_em := null; else new.fechado_em := now(); end if;
    insert into public.alteracoes (autor, descricao) values (auth.uid(),
      format('Mês %s %s', to_char(new.mes, 'MM/YYYY'), case when new.status = 'fechado' then 'fechado' else 'reaberto para correção' end));
  elsif tg_op = 'INSERT' and new.status = 'fechado' then
    new.fechado_em := now();
    insert into public.alteracoes (autor, descricao) values (auth.uid(), format('Mês %s fechado', to_char(new.mes, 'MM/YYYY')));
  end if;
  return new;
end $$;

drop trigger if exists trg_audita_mes on public.meses;
create trigger trg_audita_mes before insert or update on public.meses
  for each row execute function public.audita_mes();

-- =====================================================================
-- Segurança (Row Level Security): cada um só vê o que é seu
-- =====================================================================
alter table public.unidades    enable row level security;
alter table public.pessoas     enable row level security;
alter table public.meses       enable row level security;
alter table public.metas_loja  enable row level security;
alter table public.lancamentos enable row level security;
alter table public.pagamentos  enable row level security;
alter table public.alteracoes  enable row level security;

drop policy if exists unidades_ler on public.unidades;
create policy unidades_ler on public.unidades for select to authenticated using (true);

drop policy if exists pessoas_ler on public.pessoas;
create policy pessoas_ler on public.pessoas for select to authenticated
  using (auth_id = auth.uid() or public.eh_financeiro());
drop policy if exists pessoas_admin on public.pessoas;
create policy pessoas_admin on public.pessoas for update to authenticated
  using (public.eh_admin()) with check (public.eh_admin());
drop policy if exists pessoas_admin_ins on public.pessoas;
create policy pessoas_admin_ins on public.pessoas for insert to authenticated
  with check (public.eh_admin());

drop policy if exists meses_ler on public.meses;
create policy meses_ler on public.meses for select to authenticated using (true);
drop policy if exists meses_admin_ins on public.meses;
create policy meses_admin_ins on public.meses for insert to authenticated with check (public.eh_admin());
drop policy if exists meses_admin_upd on public.meses;
create policy meses_admin_upd on public.meses for update to authenticated using (public.eh_admin()) with check (public.eh_admin());

drop policy if exists metas_loja_ler on public.metas_loja;
create policy metas_loja_ler on public.metas_loja for select to authenticated using (true);
drop policy if exists metas_loja_ins on public.metas_loja;
create policy metas_loja_ins on public.metas_loja for insert to authenticated with check (public.eh_admin() and public.mes_aberto(mes));
drop policy if exists metas_loja_upd on public.metas_loja;
create policy metas_loja_upd on public.metas_loja for update to authenticated using (public.eh_admin() and public.mes_aberto(mes)) with check (public.eh_admin() and public.mes_aberto(mes));

drop policy if exists lanc_ler on public.lancamentos;
create policy lanc_ler on public.lancamentos for select to authenticated
  using (pessoa = public.minha_pessoa() or public.eh_financeiro());
drop policy if exists lanc_ins on public.lancamentos;
create policy lanc_ins on public.lancamentos for insert to authenticated
  with check (public.eh_admin() and public.mes_aberto(mes));
drop policy if exists lanc_upd on public.lancamentos;
create policy lanc_upd on public.lancamentos for update to authenticated
  using (public.eh_admin() and public.mes_aberto(mes)) with check (public.eh_admin() and public.mes_aberto(mes));
drop policy if exists lanc_del on public.lancamentos;
create policy lanc_del on public.lancamentos for delete to authenticated
  using (public.eh_admin() and public.mes_aberto(mes));

drop policy if exists pag_ler on public.pagamentos;
create policy pag_ler on public.pagamentos for select to authenticated
  using (pessoa = public.minha_pessoa() or public.eh_financeiro());
drop policy if exists pag_ins on public.pagamentos;
create policy pag_ins on public.pagamentos for insert to authenticated with check (public.eh_financeiro());
drop policy if exists pag_upd on public.pagamentos;
create policy pag_upd on public.pagamentos for update to authenticated using (public.eh_financeiro()) with check (public.eh_financeiro());

drop policy if exists alt_ler on public.alteracoes;
create policy alt_ler on public.alteracoes for select to authenticated using (public.eh_admin());

-- Permissões de execução
grant execute on function public.resumo_unidades(date) to authenticated;
grant execute on function public.comissao_geral(date) to authenticated;
grant execute on function public.eh_admin() to authenticated;
grant execute on function public.eh_financeiro() to authenticated;
revoke execute on function public.resumo_unidades(date) from anon;
revoke execute on function public.comissao_geral(date) from anon;

-- Permissões de tabela para usuários logados (as regras acima filtram as linhas)
grant select on public.unidades to authenticated;
grant select, insert, update on public.pessoas to authenticated;
grant execute on function public.minha_pessoa() to authenticated;
grant select, insert, update on public.meses to authenticated;
grant select, insert, update on public.metas_loja to authenticated;
grant select, insert, update, delete on public.lancamentos to authenticated;
grant select, insert, update on public.pagamentos to authenticated;
grant select on public.alteracoes to authenticated;

-- =====================================================================
-- PRIMEIRO ACESSO DO ADMINISTRADOR
-- Troque pelo seu e-mail (em minúsculas) e rode. Depois abra o site,
-- clique em "Primeiro acesso" e crie sua senha com este mesmo e-mail.
--
--   insert into public.pessoas (nome, email, is_admin) values ('Matheus', 'seu-email@gmail.com', true);
-- =====================================================================
