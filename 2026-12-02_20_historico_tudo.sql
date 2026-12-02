-- =====================================================================
-- Migração 2026-12-02 · 20 — Histórico: registrar tudo o que é feito
-- Não apaga nenhum dado.
--  • Área automática em cada linha do histórico (e nas antigas)
--  • Lançamento: mostra só o que mudou (antes repetia meta/vendido iguais)
--  • E-mails enviados, avisos lidos, novo código de convite, grupos da Tabela
--  • Entrada no sistema (registrar_acesso, no máximo 1 vez a cada 30 min)
-- =====================================================================

create or replace function public._area_hist(d text)
returns text language sql immutable as $$
  select case
    when d ~* '^Importação' then 'Importação'
    when d ~* '^(Tabela de comissão|Comissões recalculadas|Comissão de .* pela Tabela|Combinado especial|Grupo da Tabela)' then 'Tabela de comissão'
    when d ~* '^Mês ' then 'Fechamento'
    when d ~* '(entrou no sistema)$' then 'Acesso'
    when d ~* '(atualizou os dados do cadastro|criou a conta)' then 'Pessoas'
    when d ~* '^E-mail' then 'E-mails'
    when d ~* '^\S.*\(\d\d/\d{4}\):' then 'Lançamentos'
    else 'Outros' end
$$;

create or replace function public.alteracoes_area()
returns trigger language plpgsql as $$
begin
  if new.area is null then new.area := public._area_hist(new.descricao); end if;
  return new;
end $$;
drop trigger if exists trg_alteracoes_area on public.alteracoes;
create trigger trg_alteracoes_area before insert on public.alteracoes for each row execute function public.alteracoes_area();
update public.alteracoes set area = public._area_hist(descricao) where area is null;

-- lançamento: só os campos que mudaram
create or replace function public.audita_lancamento()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text; m text[] := '{}';
begin
  select nome into n from public.pessoas where id = coalesce(new.pessoa, old.pessoa);
  if tg_op = 'UPDATE' then
    if old.meta is distinct from new.meta then m := m || format('meta %s → %s', coalesce(old.meta::text, '—'), coalesce(new.meta::text, '—')); end if;
    if old.vendido is distinct from new.vendido then m := m || format('vendido %s → %s', coalesce(old.vendido::text, '—'), coalesce(new.vendido::text, '—')); end if;
    if old.comissao is distinct from new.comissao then m := m || format('comissão %s → %s', coalesce(old.comissao::text, '—'), coalesce(new.comissao::text, '—')); end if;
    if old.ajuste_comissao is distinct from new.ajuste_comissao or old.ajuste_motivo is distinct from new.ajuste_motivo then
      m := m || format('ajuste %s%s', coalesce(new.ajuste_comissao::text, '0'), coalesce(' (' || nullif(new.ajuste_motivo, '') || ')', '')); end if;
    if array_length(m, 1) > 0 then
      insert into public.alteracoes (autor, descricao, area) values (auth.uid(), format('%s (%s): %s', n, to_char(new.mes, 'MM/YYYY'), array_to_string(m, ' · ')), 'Lançamentos');
    end if;
    new.atualizado_em := now();
    return new;
  end if;
  insert into public.alteracoes (autor, descricao, area) values (auth.uid(), format('%s (%s): lançamento apagado', n, to_char(old.mes, 'MM/YYYY')), 'Lançamentos');
  return old;
end $$;

create or replace function public.audita_envio()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._hist('E-mails', format('E-mail %s para %s: %s%s',
    case when new.ok then 'enviado' else 'NÃO enviado' end, new.para, new.assunto,
    case when new.tipo = 'aniversario' then ' (automático de aniversário)' else '' end));
  return new;
end $$;
drop trigger if exists trg_audita_envio on public.envios;
create trigger trg_audita_envio after insert on public.envios for each row execute function public.audita_envio();

create or replace function public.audita_aviso_lido()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text; t text;
begin
  select nome into n from public.pessoas where id = new.pessoa;
  select titulo into t from public.avisos where id = new.aviso;
  perform public._hist('Avisos', format('%s leu o aviso "%s"', n, t));
  return new;
end $$;
drop trigger if exists trg_audita_aviso_lido on public.avisos_lidos;
create trigger trg_audita_aviso_lido after insert on public.avisos_lidos for each row execute function public.audita_aviso_lido();

create or replace function public.audita_convite()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if new.codigo is not distinct from old.codigo then return new; end if;
  select nome into n from public.pessoas where id = new.pessoa;
  perform public._hist('Pessoas', format('Novo código de convite gerado para %s', n));
  return new;
end $$;
drop trigger if exists trg_audita_convite on public.convites;
create trigger trg_audita_convite after update on public.convites for each row execute function public.audita_convite();

create or replace function public.audita_grupo()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.comissao_grupos;
begin
  r := case when tg_op = 'DELETE' then old else new end;
  if tg_op = 'UPDATE' and new.nome is not distinct from old.nome and new.obs is not distinct from old.obs then return r; end if;
  perform public._hist('Tabela de comissão', format('Grupo da Tabela %s: %s %s', case tg_op when 'INSERT' then 'criado' when 'DELETE' then 'removido' else 'alterado' end, r.codigo, coalesce(r.nome, '')));
  return r;
end $$;
drop trigger if exists trg_audita_grupo on public.comissao_grupos;
create trigger trg_audita_grupo after insert or update or delete on public.comissao_grupos for each row execute function public.audita_grupo();

-- entrada no sistema (o app chama ao abrir; repete no máximo a cada 30 min)
create or replace function public.registrar_acesso()
returns void language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if auth.uid() is null then return; end if;
  select nome into n from public.pessoas where auth_id = auth.uid();
  if n is null then return; end if;
  if exists (select 1 from public.alteracoes where autor = auth.uid() and area = 'Acesso' and em > now() - interval '30 minutes') then return; end if;
  insert into public.alteracoes (autor, descricao, area) values (auth.uid(), format('%s entrou no sistema', n), 'Acesso');
end $$;
revoke execute on function public.registrar_acesso() from public, anon;
grant execute on function public.registrar_acesso() to authenticated;

create index if not exists alteracoes_autor_idx on public.alteracoes (autor, em desc);

revoke execute on function public.audita_lancamento(), public.audita_envio(), public.audita_aviso_lido(), public.audita_convite(),
  public.audita_grupo() from public, anon, authenticated;
