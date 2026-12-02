-- =====================================================================
-- Migração 2026-12-02 · 19 — Histórico completo do sistema
-- Não apaga nenhum dado.
--
-- Passa a registrar em "alteracoes" (com a área e quem fez):
--  • Pagamentos marcados / desmarcados como pagos
--  • Pessoas: cadastro, mudança de dados e permissões, conta criada, inativação
--  • Meta da loja · metas individuais lançadas pela primeira vez
--  • Avisos publicados, editados ou desativados
--  • Combinados especiais · vínculos de código do Órix
-- O que já era registrado continua (lançamentos, fechamento, Tabela, importações).
-- =====================================================================

alter table public.alteracoes add column if not exists area text;
create index if not exists alteracoes_em_idx on public.alteracoes (em desc);

-- ajudante: grava uma linha no histórico
create or replace function public._hist(p_area text, p_texto text)
returns void language sql security definer set search_path = public as $$
  insert into public.alteracoes (autor, descricao, area) values (auth.uid(), p_texto, p_area)
$$;
revoke execute on function public._hist(text, text) from public, anon, authenticated;

create or replace function public.audita_pagamento()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if tg_op = 'UPDATE' and new.pago is not distinct from old.pago then return new; end if;
  select nome into n from public.pessoas where id = new.pessoa;
  perform public._hist('Pagamentos', format('%s (%s · %s): %s', n, case new.tipo when 'geral' then 'comissão geral' else 'vendas' end,
                       to_char(new.mes, 'MM/YYYY'), case when new.pago then 'marcado como PAGO' else 'pagamento desmarcado' end));
  return new;
end $$;
drop trigger if exists trg_audita_pagamento on public.pagamentos;
create trigger trg_audita_pagamento after insert or update on public.pagamentos for each row execute function public.audita_pagamento();

create or replace function public.audita_pessoa()
returns trigger language plpgsql security definer set search_path = public as $$
declare m text[] := '{}';
begin
  if tg_op = 'INSERT' then
    perform public._hist('Pessoas', format('Pessoa cadastrada: %s%s', new.nome, coalesce(' (' || new.email || ')', '')));
    return new;
  end if;
  if tg_op = 'DELETE' then perform public._hist('Pessoas', format('Pessoa removida: %s', old.nome)); return old; end if;
  if old.auth_id is null and new.auth_id is not null then perform public._hist('Pessoas', format('%s criou a conta no sistema', new.nome)); end if;
  if old.nome is distinct from new.nome then m := m || format('nome %s → %s', old.nome, new.nome); end if;
  if old.email is distinct from new.email then m := m || format('e-mail %s → %s', old.email, new.email); end if;
  if old.unidade is distinct from new.unidade then m := m || format('unidade %s → %s', old.unidade, new.unidade); end if;
  if old.is_vendedor is distinct from new.is_vendedor then m := m || ('vendedor: ' || case when new.is_vendedor then 'sim' else 'não' end); end if;
  if old.sem_comissao is distinct from new.sem_comissao then m := m || ('sem comissão: ' || case when new.sem_comissao then 'sim' else 'não' end); end if;
  if old.is_financeiro is distinct from new.is_financeiro then m := m || ('financeiro: ' || case when new.is_financeiro then 'sim' else 'não' end); end if;
  if old.is_admin is distinct from new.is_admin then m := m || ('administrador: ' || case when new.is_admin then 'sim' else 'não' end); end if;
  if old.is_leitura is distinct from new.is_leitura then m := m || ('somente leitura: ' || case when new.is_leitura then 'sim' else 'não' end); end if;
  if old.pct_geral is distinct from new.pct_geral or old.base_geral is distinct from new.base_geral then
    m := m || format('comissão geral %s%% %s → %s%% %s', coalesce(old.pct_geral::text, '—'), coalesce(old.base_geral, ''), coalesce(new.pct_geral::text, '—'), coalesce(new.base_geral, '')); end if;
  if old.inicio is distinct from new.inicio then m := m || format('início %s → %s', old.inicio, new.inicio); end if;
  if old.ativo is distinct from new.ativo then m := m || case when new.ativo then 'reativado' else 'INATIVADO' end; end if;
  if array_length(m, 1) > 0 then perform public._hist('Pessoas', format('%s: %s', new.nome, array_to_string(m, ' · '))); end if;
  return new;
end $$;
drop trigger if exists trg_audita_pessoa on public.pessoas;
create trigger trg_audita_pessoa after insert or update or delete on public.pessoas for each row execute function public.audita_pessoa();

create or replace function public.audita_meta_loja()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.valor is not distinct from old.valor then return new; end if;
  perform public._hist('Metas', format('Meta da loja %s (%s): %s → %s', new.unidade, to_char(new.mes, 'MM/YYYY'),
                       case when tg_op = 'UPDATE' then old.valor::text else '—' end, new.valor));
  return new;
end $$;
drop trigger if exists trg_audita_meta_loja on public.metas_loja;
create trigger trg_audita_meta_loja after insert or update on public.metas_loja for each row execute function public.audita_meta_loja();

-- meta individual lançada pela primeira vez (as mudanças já eram registradas)
create or replace function public.audita_lanc_novo()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if new.meta is null or auth.uid() is null then return new; end if;
  select nome into n from public.pessoas where id = new.pessoa;
  perform public._hist('Metas', format('%s (%s): meta definida em %s', n, to_char(new.mes, 'MM/YYYY'), new.meta));
  return new;
end $$;
drop trigger if exists trg_audita_lanc_novo on public.lancamentos;
create trigger trg_audita_lanc_novo after insert on public.lancamentos for each row execute function public.audita_lanc_novo();

create or replace function public.audita_aviso()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then perform public._hist('Avisos', format('Aviso publicado: "%s"', new.titulo));
  elsif old.ativo and not new.ativo then perform public._hist('Avisos', format('Aviso desativado: "%s"', new.titulo));
  elsif old.titulo is distinct from new.titulo or old.mensagem is distinct from new.mensagem or old.fixado_ate is distinct from new.fixado_ate or (not old.ativo and new.ativo) then
    perform public._hist('Avisos', format('Aviso editado: "%s"', new.titulo));
  end if;
  return new;
end $$;
drop trigger if exists trg_audita_aviso on public.avisos;
create trigger trg_audita_aviso after insert or update on public.avisos for each row execute function public.audita_aviso();

create or replace function public.audita_especial()
returns trigger language plpgsql security definer set search_path = public as $$
declare r public.comissao_especial; n text;
begin
  r := case when tg_op = 'DELETE' then old else new end;
  select nome into n from public.pessoas where id = r.pessoa;
  perform public._hist('Tabela de comissão', format('Combinado especial %s · %s: %s', case tg_op when 'INSERT' then 'criado' when 'DELETE' then 'removido' else 'alterado' end, n, coalesce(r.descricao, r.produto)));
  return r;
end $$;
drop trigger if exists trg_audita_especial on public.comissao_especial;
create trigger trg_audita_especial after insert or update or delete on public.comissao_especial for each row execute function public.audita_especial();

create or replace function public.audita_orix()
returns trigger language plpgsql security definer set search_path = public as $$
declare n text;
begin
  if tg_op = 'UPDATE' and new.tipo is not distinct from old.tipo and new.pessoa is not distinct from old.pessoa then return new; end if;
  select nome into n from public.pessoas where id = new.pessoa;
  perform public._hist('Importação', format('Código Órix %s (%s) → %s', new.codigo, new.nome,
                       case new.tipo when 'loja' then 'só total da loja' when 'ignorar' then 'não conta' else coalesce(n, '—') end));
  return new;
end $$;
drop trigger if exists trg_audita_orix on public.orix_vendedores;
create trigger trg_audita_orix after insert or update on public.orix_vendedores for each row execute function public.audita_orix();

revoke execute on function public.audita_pagamento(), public.audita_pessoa(), public.audita_meta_loja(), public.audita_lanc_novo(),
  public.audita_aviso(), public.audita_especial(), public.audita_orix() from public, anon, authenticated;
