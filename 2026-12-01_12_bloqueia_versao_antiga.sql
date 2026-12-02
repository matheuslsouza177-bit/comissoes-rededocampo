-- =====================================================================
-- Migração 2026-12-01 · 12 — Importação de liquidados recusa versão antiga
-- Uma tela aberta antes da atualização mandava a comissão do Órix no lugar
-- da comissão pela Tabela. Agora, se o arquivo não trouxer "comissao_orix"
-- (só a versão nova manda), a importação é recusada com aviso para recarregar.
-- =====================================================================
create or replace function public.importar_liquidados(p_unidade text, p_mes date, p_arquivo text, p_periodo text, p_notas jsonb)
returns int language plpgsql security definer set search_path = public as $$
begin
  if not public.eh_admin() then raise exception 'SO_ADMIN'; end if;
  if jsonb_array_length(p_notas) > 0 and not (p_notas->0 ? 'comissao_orix') then
    raise exception 'VERSAO_ANTIGA: atualize a página (Ctrl+Shift+R ou ⌘+Shift+R) e importe de novo';
  end if;
  return public._gravar_notas('liquidado', p_unidade, p_mes, p_arquivo, p_periodo, p_notas);
end $$;
revoke execute on function public.importar_liquidados(text, date, text, text, jsonb) from public, anon;
grant execute on function public.importar_liquidados(text, date, text, text, jsonb) to authenticated;
