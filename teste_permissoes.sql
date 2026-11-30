-- =====================================================================
-- TESTE DE PERMISSÕES (só leitura: não altera nada)
-- Mostra o que uma pessoa consegue ver, como se ela estivesse logada.
--
-- Como usar no SQL Editor do Supabase:
--   1. Cole este arquivo.
--   2. No botão de papel ao lado de "Run" (vem escrito "postgres"), escolha
--      "authenticated" e depois a pessoa (ex.: um vendedor).
--   3. Clique em Run. Aparece uma linha só. Repita com o financeiro e com você.
--
-- O que esperar:
--   vendedor   → pessoas_visiveis = 1 e todos os "de_outros" = 0,
--                convites_visiveis = 0, eh_admin = false, eh_financeiro = false
--                (avisos_visiveis = só os avisos que são para ele)
--   financeiro → vê todas as pessoas, lançamentos e pagamentos;
--                convites_visiveis = 0, eh_admin = false
--   admin      → vê tudo; eh_admin = true
-- =====================================================================
select
  (select nome from public.pessoas where auth_id = auth.uid())                      as quem,
  (select count(*) from public.pessoas)                                             as pessoas_visiveis,
  (select count(*) from public.lancamentos
     where pessoa is distinct from public.minha_pessoa())                           as lancamentos_de_outros,
  (select count(*) from public.pagamentos
     where pessoa is distinct from public.minha_pessoa())                           as pagamentos_de_outros,
  (select count(*) from public.comissao_geral(date_trunc('month', now())::date)
     where pessoa is distinct from public.minha_pessoa())                           as comissao_geral_de_outros,
  (select count(*) from public.alteracoes)                                          as alteracoes_visiveis,
  (select count(*) from public.convites)                                            as convites_visiveis,
  (select count(*) from public.avisos)                                              as avisos_visiveis,
  (select count(*) from public.avisos_lidos
     where pessoa is distinct from public.minha_pessoa())                           as leituras_de_outros,
  public.eh_admin()                                                                 as eh_admin,
  public.eh_financeiro()                                                            as eh_financeiro;
