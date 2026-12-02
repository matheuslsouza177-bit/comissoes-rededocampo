-- =====================================================================
-- Migração 2026-12-01 · 09 — Ajustes de segurança e índices
-- Não apaga nenhum dado e não muda nenhuma regra de acesso.
--
--  • Visitante (não logado) deixa de poder chamar funções internas.
--    Gatilhos continuam funcionando normalmente (o Postgres não exige
--    permissão de EXECUTE para disparar gatilho).
--  • Funções novas dos aniversários com search_path fixo.
--  • Índices nas chaves estrangeiras (velocidade quando crescer).
-- =====================================================================

-- Gatilhos: ninguém precisa chamar direto
revoke execute on function public.audita_faixa(), public.audita_lancamento(), public.audita_mes(),
  public.cria_convite(), public.ligar_conta_existente(), public.limpa_sem_comissao(),
  public.vincular_login(), public.rls_auto_enable()
  from public, anon, authenticated;

-- Checagens usadas nas regras de acesso: só para quem está logado
revoke execute on function public.eh_admin(), public.eh_financeiro(), public.eh_para(text, text, uuid),
  public.mes_aberto(date), public.mes_visivel(date), public.minha_pessoa()
  from public, anon;
grant execute on function public.eh_admin(), public.eh_financeiro(), public.eh_para(text, text, uuid),
  public.mes_aberto(date), public.mes_visivel(date), public.minha_pessoa()
  to authenticated, service_role;

alter function public._aniv_em(date, int) set search_path = public;
alter function public._prox_aniv(date, date) set search_path = public;
alter function public.hoje_br() set search_path = public;

create index if not exists avisos_autor_idx           on public.avisos (autor);
create index if not exists avisos_lidos_pessoa_idx    on public.avisos_lidos (pessoa);
create index if not exists importacoes_unidade_idx    on public.importacoes (unidade, mes);
create index if not exists orix_vendedores_pessoa_idx on public.orix_vendedores (pessoa);
create index if not exists pagamentos_pago_por_idx    on public.pagamentos (pago_por);
create index if not exists pessoas_base_geral_idx     on public.pessoas (base_geral);
create index if not exists pessoas_unidade_idx        on public.pessoas (unidade);
create index if not exists vendas_notas_unidade_idx   on public.vendas_notas (unidade);
