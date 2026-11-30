-- =====================================================================
-- Migração 2026-11-30 · 04 — Cadastro completo obrigatório
-- Não apaga nenhum dado. Pode rodar mais de uma vez sem problema.
--
-- Depois de entrar, cada pessoa precisa informar nome completo, data de
-- nascimento e celular. A pessoa só consegue alterar os PRÓPRIOS dados, e
-- só esses três campos (não mexe em permissões, unidade, comissão etc.).
-- Quem vê esses dados: a própria pessoa, o administrador e o financeiro
-- (mesma regra que já vale para o cadastro de pessoas).
-- =====================================================================

alter table public.pessoas
  add column if not exists nome_completo  text,
  add column if not exists nascimento     date,
  add column if not exists celular        text,   -- só números, com DDD
  add column if not exists cadastro_ok_em timestamptz;

create or replace function public.completar_cadastro(p_nome text, p_nascimento date, p_celular text)
returns void language plpgsql security definer set search_path = public as $$
declare v_nome text := regexp_replace(trim(coalesce(p_nome, '')), '\s+', ' ', 'g');
        v_cel  text := regexp_replace(coalesce(p_celular, ''), '\D', '', 'g');
        v_quem text;
begin
  if auth.uid() is null then raise exception 'NAO_LOGADO'; end if;
  if length(v_nome) < 5 or position(' ' in v_nome) = 0 or length(v_nome) > 120 then raise exception 'NOME_INVALIDO'; end if;
  if p_nascimento is null or p_nascimento < date '1930-01-01' or p_nascimento > (current_date - interval '14 years') then raise exception 'NASCIMENTO_INVALIDO'; end if;
  if length(v_cel) not in (10, 11) then raise exception 'CELULAR_INVALIDO'; end if;

  update public.pessoas
     set nome_completo = v_nome, nascimento = p_nascimento, celular = v_cel, cadastro_ok_em = now()
   where auth_id = auth.uid() and ativo
  returning nome into v_quem;
  if v_quem is null then raise exception 'SEM_CADASTRO'; end if;

  insert into public.alteracoes (autor, descricao) values (auth.uid(), format('%s atualizou os dados do cadastro', v_quem));
end $$;

revoke execute on function public.completar_cadastro(text, date, text) from public, anon;
grant execute on function public.completar_cadastro(text, date, text) to authenticated;
