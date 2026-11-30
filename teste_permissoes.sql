-- =====================================================================
-- TESTE DE PERMISSÕES — automático (não altera nada)
--
-- Como usar: SQL Editor → New query → cole tudo → Run.
-- Não precisa mexer no botão "postgres".
--
-- O teste pega um vendedor, uma pessoa do financeiro e um administrador e
-- mostra o que cada um consegue ver. Se a pessoa ainda não criou a senha, o
-- teste "empresta" por um instante o login do administrador para ela.
--
-- O resultado aparece em VERMELHO, como se fosse um erro: é de propósito.
-- Terminar em "erro" faz o banco DESFAZER tudo o que aconteceu dentro do
-- teste (inclusive o empréstimo do login). Nada fica gravado.
-- NUNCA apague a última linha "raise exception".
--
-- O que esperar:
--   VENDEDOR   → pessoas=1, lançamentos/pagamentos/comissão geral/leituras de outros=0,
--                convites=0, alterações=0, notas de venda=0, resumo de vendas=0,
--                admin=não, financeiro=não
--   FINANCEIRO → pessoas=todas, convites=0, alterações=0, notas de venda=0,
--                resumo de vendas=0, admin=não, financeiro=sim
--   ADMIN      → vê tudo, admin=sim
-- =====================================================================
do $$
declare
  rotulos text[] := array['VENDEDOR', 'FINANCEIRO', 'ADMIN'];
  alvos uuid[];          -- pessoas.id de cada perfil
  adm_auth uuid;         -- login do administrador (para emprestar)
  v_auth uuid; emprestado boolean;
  r text := '';
  v_quem text; v_pes bigint; v_lanc bigint; v_pag bigint; v_cg bigint; v_alt bigint;
  v_conv bigint; v_av bigint; v_lid bigint; v_not bigint; v_ox bigint; v_adm boolean; v_fin boolean;
begin
  alvos := array[
    (select id from public.pessoas where is_vendedor and not coalesce(sem_comissao, false) and not is_admin and not is_financeiro and ativo order by (auth_id is null), nome limit 1),
    (select id from public.pessoas where is_financeiro and not is_admin and ativo order by (auth_id is null), nome limit 1),
    (select id from public.pessoas where is_admin and auth_id is not null and ativo order by nome limit 1)];
  select auth_id into adm_auth from public.pessoas where id = alvos[3];

  for i in 1..3 loop
    if alvos[i] is null then
      r := r || E'\n\n' || rotulos[i] || ': ninguém com este perfil cadastrado.';
      continue;
    end if;

    select auth_id into v_auth from public.pessoas where id = alvos[i];
    emprestado := v_auth is null;
    if emprestado then
      if adm_auth is null then
        r := r || E'\n\n' || rotulos[i] || ': sem login para emprestar.';
        continue;
      end if;
      update public.pessoas set auth_id = null where auth_id = adm_auth;   -- empresta o login do admin...
      update public.pessoas set auth_id = adm_auth where id = alvos[i];    -- ...para esta pessoa
      v_auth := adm_auth;
    end if;

    -- "entra" como a pessoa
    perform set_config('request.jwt.claims', json_build_object('sub', v_auth, 'role', 'authenticated')::text, true);
    perform set_config('role', 'authenticated', true);

    select nome into v_quem from public.pessoas where auth_id = auth.uid();
    select count(*) into v_pes from public.pessoas;
    select count(*) into v_lanc from public.lancamentos where pessoa is distinct from public.minha_pessoa();
    select count(*) into v_pag from public.pagamentos where pessoa is distinct from public.minha_pessoa();
    select count(*) into v_cg from public.comissao_geral(date_trunc('month', now())::date) where pessoa is distinct from public.minha_pessoa();
    select count(*) into v_alt from public.alteracoes;
    select count(*) into v_conv from public.convites;
    select count(*) into v_av from public.avisos;
    select count(*) into v_lid from public.avisos_lidos where pessoa is distinct from public.minha_pessoa();
    select count(*) into v_not from public.vendas_notas;
    select count(*) into v_ox from public.vendas_resumo(date_trunc('month', now())::date);
    v_adm := public.eh_admin();
    v_fin := public.eh_financeiro();

    -- "sai" e devolve o login emprestado
    perform set_config('role', 'none', true);
    if emprestado then
      update public.pessoas set auth_id = null where id = alvos[i];
      update public.pessoas set auth_id = adm_auth where id = alvos[3];
    end if;

    r := r || format(E'\n\n%s (%s%s):\n  pessoas=%s · lançamentos de outros=%s · pagamentos de outros=%s · comissão geral de outros=%s\n  alterações=%s · convites=%s · avisos=%s · leituras de outros=%s\n  notas de venda=%s · resumo de vendas=%s · admin=%s · financeiro=%s',
      rotulos[i], coalesce(v_quem, '?'), case when emprestado then ', simulado' else '' end,
      v_pes, v_lanc, v_pag, v_cg, v_alt, v_conv, v_av, v_lid, v_not, v_ox,
      case when v_adm then 'sim' else 'não' end, case when v_fin then 'sim' else 'não' end);
  end loop;

  raise exception E'RESULTADO DO TESTE (nada foi alterado):%', r;
end $$;
