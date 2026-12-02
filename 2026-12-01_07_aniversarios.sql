-- =====================================================================
-- Migração 2026-12-01 · 07 — Aniversários
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
--  • Aviso no sistema: quem está logado vê quem faz aniversário hoje
--    (e o administrador vê os próximos 7 dias). Só nome, unidade e dia/mês;
--    o ano de nascimento não aparece.
--  • E-mail de parabéns: todo dia às 8h (horário de Brasília) o Supabase chama
--    a função "aniversarios", que manda um e-mail para cada aniversariante.
--    Não manda duas vezes no mesmo dia (confere a tabela "envios").
--  • A data vem do cadastro completo (migração 04): nascimento.
-- =====================================================================

-- Aniversário num ano (29/02 vira 28/02 em ano não bissexto)
create or replace function public._aniv_em(nasc date, ano int)
returns date language sql immutable as $$
  select case when extract(month from nasc) = 2 and extract(day from nasc) = 29
               and not (ano % 4 = 0 and (ano % 100 <> 0 or ano % 400 = 0))
              then make_date(ano, 2, 28)
              else make_date(ano, extract(month from nasc)::int, extract(day from nasc)::int) end
$$;

-- Próximo aniversário a partir de "ref" (inclui o próprio dia)
create or replace function public._prox_aniv(nasc date, ref date)
returns date language sql immutable as $$
  select case when public._aniv_em(nasc, extract(year from ref)::int) >= ref
              then public._aniv_em(nasc, extract(year from ref)::int)
              else public._aniv_em(nasc, extract(year from ref)::int + 1) end
$$;

create or replace function public.hoje_br()
returns date language sql stable as $$ select (now() at time zone 'America/Sao_Paulo')::date $$;

-- Para o aviso no sistema (qualquer pessoa logada)
create or replace function public.aniversariantes(p_dias int default 0)
returns table (pessoa uuid, nome text, unidade text, dia date, hoje boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.nome, p.unidade, public._prox_aniv(p.nascimento, public.hoje_br()),
         public._prox_aniv(p.nascimento, public.hoje_br()) = public.hoje_br()
    from public.pessoas p
   where p.ativo and p.nascimento is not null and auth.uid() is not null
     and public._prox_aniv(p.nascimento, public.hoje_br()) <= public.hoje_br() + least(greatest(coalesce(p_dias, 0), 0), 31)
   order by 4, p.nome
$$;
revoke execute on function public.aniversariantes(int) from public, anon;
grant execute on function public.aniversariantes(int) to authenticated;

-- Para o e-mail (só a função do servidor usa)
create or replace function public.aniversariantes_email()
returns table (pessoa uuid, nome text, nome_completo text, email text, unidade text)
language sql stable security definer set search_path = public as $$
  select p.id, p.nome, p.nome_completo, p.email, p.unidade
    from public.pessoas p
   where p.ativo and p.nascimento is not null and p.email is not null
     and public._prox_aniv(p.nascimento, public.hoje_br()) = public.hoje_br()
$$;
revoke execute on function public.aniversariantes_email() from public, anon, authenticated;
grant execute on function public.aniversariantes_email() to service_role;

-- Agendamento diário
create extension if not exists pg_net;
create extension if not exists pg_cron;

-- Senha interna que o agendamento manda para a função (guardada no Vault)
do $$ begin
  if not exists (select 1 from vault.secrets where name = 'aniversario_cron') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'aniversario_cron', 'Chave do agendamento dos e-mails de aniversário');
  end if;
end $$;

create or replace function public.segredo_aniversario()
returns text language sql stable security definer set search_path = public as $$
  select decrypted_secret from vault.decrypted_secrets where name = 'aniversario_cron'
$$;
revoke execute on function public.segredo_aniversario() from public, anon, authenticated;
grant execute on function public.segredo_aniversario() to service_role;

select cron.unschedule('emails-aniversario') where exists (select 1 from cron.job where jobname = 'emails-aniversario');
select cron.schedule('emails-aniversario', '0 11 * * *', $cron$
  select net.http_post(
    url     := 'https://pdouhnvzsndpvnyzgumn.supabase.co/functions/v1/aniversarios',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-cron', (select decrypted_secret from vault.decrypted_secrets where name = 'aniversario_cron')),
    body    := '{}'::jsonb)
$cron$);
