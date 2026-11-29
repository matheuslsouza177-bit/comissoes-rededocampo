-- =====================================================================
-- Equipe inicial — rode DEPOIS do schema.sql (SQL Editor → New query → Run).
-- Pode rodar de novo: quem já estiver cadastrado é ignorado.
-- E-mails "pendente.…@rededocampo.invalid" são provisórios: troque no sistema
-- (Pessoas e permissões → Editar) quando tiver o e-mail verdadeiro.
-- Confira as permissões de cada um no sistema depois.
-- =====================================================================

-- 1) VOCÊ (administrador): troque pelo seu e-mail, em minúsculas
insert into public.pessoas (nome, email, is_admin)
values ('Matheus', 'SEU-EMAIL@gmail.com', true)
on conflict (email) do nothing;

-- 2) Equipe (Itanhandu = 'ita', Pouso Alto = 'pa')
insert into public.pessoas (nome, email, unidade, is_vendedor, is_financeiro, pct_geral, base_geral) values
  ('Camila', 'miihcamilag2@gmail.com', 'ita', true, false, null, null),
  ('Amanda', 'amandarodrigues791@gmail.com', 'ita', true, false, null, null),
  ('Elizabeth', 'eliza0308@gmail.com', 'ita', true, false, null, null),
  ('Giovanna', 'giovanna.martins0301@gmail.com', 'ita', true, false, null, null),
  ('Leonel', 'costaleonel96@gmail.com', 'ita', true, false, null, null),
  ('Luigi Paiva', 'luigipaiva050@gmail.com', 'ita', true, false, null, null),
  ('Ricardo', 'rs048090@gmail.com', 'ita', true, false, null, null),
  ('Luís Miguel', 'luismiguel1704gnogueira@gmail.com', 'ita', true, false, null, null),
  ('Nicolas', 'pendente.nicolas@rededocampo.invalid', 'ita', true, false, null, null),
  ('Andréa', 'pendente.andrea@rededocampo.invalid', 'ita', false, true, 0.03, 'ita'),
  ('Wanda', 'pendente.wanda@rededocampo.invalid', 'ita', true, false, null, null),
  ('Luigi Mota', 'pendente.luigimota@rededocampo.invalid', 'ita', true, false, null, null),
  ('Dara', 'pendente.dara@rededocampo.invalid', 'pa', true, false, null, null),
  ('Ismael', 'pendente.ismael@rededocampo.invalid', 'pa', false, false, 0.05, 'pa'),
  ('João Dotti', 'pendente.joaodotti@rededocampo.invalid', 'pa', true, false, null, null),
  ('Larissa', 'pendente.larissa@rededocampo.invalid', 'pa', true, false, null, null),
  ('José Carlos', 'pendente.josecarlos@rededocampo.invalid', 'pa', true, false, null, null),
  ('Maurilio', 'pendente.maurilio@rededocampo.invalid', 'pa', true, false, null, null),
  ('Edson Mateus', 'pendente.edsonmateus@rededocampo.invalid', 'pa', true, false, null, null),
  ('Maria Clara', 'pendente.mariaclara@rededocampo.invalid', 'pa', true, false, null, null)
on conflict (email) do nothing;
