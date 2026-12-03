-- =====================================================================
-- correcao_criar_campanha.sql
-- Conserta o "new row violates row-level security policy" ao criar uma
-- campanha e ler o código dela na mesma chamada. NÃO mexe em tabelas nem
-- em dados: só troca uma regra de leitura (ver_minhas) da tabela campanhas.
-- A regra nova também vale quando eu sou o mestre da linha, sem consultar
-- a tabela (a consulta não enxerga a linha recém-criada).
-- Pode ser rodada mais de uma vez.
-- =====================================================================
drop policy if exists "ver_minhas" on campanhas;
create policy "ver_minhas" on campanhas for select to authenticated
    using (mestre_id = public.meu_jogador_id() or public.participo(id));
