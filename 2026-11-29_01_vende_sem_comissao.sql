-- =====================================================================
-- Migração 2026-11-29 · 01 — "Vende, mas não é comissionado"
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
-- Supabase → SQL Editor → New query → cole tudo → Run.
-- =====================================================================

-- 1) Nova marcação no cadastro de pessoas.
--    is_vendedor = true + sem_comissao = true  →  as vendas entram no total
--    da loja, mas a pessoa não tem meta, não tem comissão de venda e não
--    aparece no ranking nem nos pagamentos de venda.
alter table public.pessoas
  add column if not exists sem_comissao boolean not null default false;

comment on column public.pessoas.sem_comissao is
  'Vende, mas não é comissionado: vendas contam só para o total da loja (sem meta, sem comissão, fora do ranking).';

-- 2) Segurança extra no banco: para quem é "sem comissão", meta e comissão
--    ficam sempre vazias, mesmo que alguém tente gravar um valor.
--    (O nome começa com "trg_a_" para rodar antes da auditoria.)
create or replace function public.limpa_sem_comissao()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.pessoas where id = new.pessoa and sem_comissao) then
    new.meta := null;
    new.comissao := null;
  end if;
  return new;
end $$;

drop trigger if exists trg_a_sem_comissao on public.lancamentos;
create trigger trg_a_sem_comissao before insert or update on public.lancamentos
  for each row execute function public.limpa_sem_comissao();
