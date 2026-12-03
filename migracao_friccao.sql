-- =====================================================================
-- migracao_friccao.sql
-- Para quem JÁ rodou a versão antiga do setup_supabase.sql.
-- Troca a Fricção de "calculada (100 - Humanidade)" para uma coluna
-- independente, que começa em 0 e sobe de 5 em 5.
-- Rode UMA vez no SQL Editor. Os dados dos personagens são mantidos;
-- só a Fricção volta para 0 (por ser coluna nova).
-- Quem rodar o setup_supabase.sql novo do zero NÃO precisa deste arquivo.
-- =====================================================================
alter table personagens drop column friccao;

alter table personagens
    add column friccao int not null default 0
    check (friccao between 0 and 100 and friccao % 5 = 0);
