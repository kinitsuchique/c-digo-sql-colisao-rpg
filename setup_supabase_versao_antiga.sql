-- =====================================================================
-- setup_supabase.sql
-- Projeto: Ficha de personagem para o Colisão RPG (RPG de mesa autoral)
-- Banco: Supabase (PostgreSQL)
--
-- COMO USAR
--   1. No painel do Supabase, abra "SQL Editor" e clique em "New query".
--   2. Cole este arquivo inteiro e clique em "Run".
--   3. Confira as tabelas em "Table Editor" e o diagrama em "Database > Schema Visualizer".
--
-- ATENÇÃO: o script começa APAGANDO as tabelas (seção 0) para poder ser
-- executado de novo. Rodar outra vez zera todos os dados.
--
-- Todos os dados de exemplo são FICTÍCIOS (seção 7).
-- =====================================================================


-- =====================================================================
-- 0. REINICIAR (apaga as tabelas na ordem inversa das ligações)
-- =====================================================================
drop table if exists inventario          cascade;
drop table if exists armas               cascade;
drop table if exists personagens         cascade;
drop table if exists campanha_jogadores  cascade;
drop table if exists campanhas           cascade;
drop table if exists jogadores           cascade;


-- =====================================================================
-- 1. JOGADORES
-- Uma linha por pessoa que usa o sistema (mestre ou jogador).
-- "identity" faz o banco numerar as linhas sozinho (1, 2, 3...).
-- =====================================================================
create table jogadores (
    id          bigint generated always as identity primary key,
    nome        text        not null,
    email       text        not null unique,   -- não pode repetir
    criado_em   timestamptz not null default now()
);


-- =====================================================================
-- 2. CAMPANHAS
-- Cada campanha (mesa) tem um nome e um mestre.
-- mestre_id é CHAVE ESTRANGEIRA: aponta para a tabela jogadores.
-- "on delete restrict" impede apagar um jogador que ainda é mestre.
-- =====================================================================
create table campanhas (
    id          bigint generated always as identity primary key,
    nome        text        not null,
    descricao   text,
    mestre_id   bigint      not null references jogadores (id) on delete restrict,
    criado_em   timestamptz not null default now()
);


-- =====================================================================
-- 3. CAMPANHA_JOGADORES
-- Tabela de ligação (relação N para N): um jogador pode estar em várias
-- campanhas e uma campanha tem vários jogadores.
-- A chave primária usa as DUAS colunas juntas, então o mesmo jogador não
-- entra duas vezes na mesma campanha.
-- "on delete cascade": se a campanha ou o jogador for apagado, a
-- participação some junto.
-- =====================================================================
create table campanha_jogadores (
    campanha_id bigint      not null references campanhas (id) on delete cascade,
    jogador_id  bigint      not null references jogadores (id) on delete cascade,
    entrou_em   timestamptz not null default now(),
    primary key (campanha_id, jogador_id)
);


-- =====================================================================
-- 4. PERSONAGENS (a ficha em si: uma linha = uma ficha)
--
-- CHECK = regra que o banco obriga. Se alguém tentar salvar um valor
-- fora da regra, o banco recusa.
--
-- Colunas calculadas (generated ... stored): o banco calcula sozinho.
--   pv_max   = 10 + 4 x Vigor
--   friccao  = 100 - Humanidade   (o oposto da Humanidade)
--
-- A chave estrangeira composta (campanha_id, jogador_id) garante que o
-- dono da ficha realmente participa da campanha dela.
-- =====================================================================
create table personagens (
    id              bigint generated always as identity primary key,
    jogador_id      bigint  not null,
    campanha_id     bigint  not null,

    nome            text    not null,
    conceito        text,                       -- conceito / passado
    especializacao  text,
    nivel           int     not null default 1
                    check (nivel between 1 and 10),

    -- Humanidade começa em 100% e muda de 5 em 5%
    humanidade      int     not null default 100
                    check (humanidade between 0 and 100 and humanidade % 5 = 0),
    friccao         int     generated always as (100 - humanidade) stored,

    -- Atributos base (escala de 1 a 10)
    intelecto       int     not null default 1 check (intelecto    between 1 and 10),
    vigor           int     not null default 1 check (vigor        between 1 and 10),
    motricidade     int     not null default 1 check (motricidade  between 1 and 10),

    -- Recursos de sobrevivência
    pv_max          int     generated always as (10 + 4 * vigor) stored,
    pv_atual        int     not null default 14
                    check (pv_atual >= 0 and pv_atual <= 10 + 4 * vigor),
    rd              int     not null default 0 check (rd >= 0),

    -- Proteção / traje
    traje_nome        text,
    traje_rd          int   not null default 0 check (traje_rd >= 0),
    traje_penalidade  text,

    notas           text,                       -- anotações, infecções e traumas
    criado_em       timestamptz not null default now(),

    foreign key (campanha_id, jogador_id)
        references campanha_jogadores (campanha_id, jogador_id) on delete cascade
);


-- =====================================================================
-- 5. ARMAS
-- Cada personagem tem no máximo 1 arma principal e 1 secundária.
-- "unique (personagem_id, tipo)" garante isso.
-- =====================================================================
create table armas (
    id              bigint generated always as identity primary key,
    personagem_id   bigint  not null references personagens (id) on delete cascade,
    tipo            text    not null check (tipo in ('principal', 'secundaria')),
    nome            text    not null,
    dano            text,
    alcance         text,
    atributo        text    check (atributo in ('MOT', 'VIG', 'INT')),
    efeito          text,
    unique (personagem_id, tipo)
);


-- =====================================================================
-- 6. INVENTARIO
-- A ficha tem 14 espaços. "posicao" diz qual espaço o item ocupa, e
-- o unique impede dois itens no mesmo espaço do mesmo personagem.
-- =====================================================================
create table inventario (
    id              bigint generated always as identity primary key,
    personagem_id   bigint   not null references personagens (id) on delete cascade,
    posicao         smallint not null check (posicao between 1 and 14),
    item            text     not null,
    marcado         boolean  not null default false,   -- a caixinha [ ] da ficha
    unique (personagem_id, posicao)
);


-- =====================================================================
-- 6.1 PERMISSÕES DO PROTÓTIPO (RLS)
-- O Supabase protege as tabelas com "Row Level Security". Para o
-- protótipo, liberamos leitura e escrita para qualquer visitante, só
-- para a página conseguir inserir e listar dados.
-- NA VERSÃO FINAL: trocar por regras com login (cada jogador vê só as
-- suas fichas e o mestre vê as da sua campanha).
-- =====================================================================
alter table jogadores          enable row level security;
alter table campanhas          enable row level security;
alter table campanha_jogadores enable row level security;
alter table personagens        enable row level security;
alter table armas              enable row level security;
alter table inventario         enable row level security;

create policy "prototipo_aberto" on jogadores          for all to anon, authenticated using (true) with check (true);
create policy "prototipo_aberto" on campanhas          for all to anon, authenticated using (true) with check (true);
create policy "prototipo_aberto" on campanha_jogadores for all to anon, authenticated using (true) with check (true);
create policy "prototipo_aberto" on personagens        for all to anon, authenticated using (true) with check (true);
create policy "prototipo_aberto" on armas              for all to anon, authenticated using (true) with check (true);
create policy "prototipo_aberto" on inventario         for all to anon, authenticated using (true) with check (true);


-- =====================================================================
-- 7. DADOS FICTÍCIOS DE EXEMPLO
-- Os ids são buscados por e-mail/nome (subselect) em vez de digitados.
-- =====================================================================
insert into jogadores (nome, email) values
    ('Mestre Exemplo',     'mestre@exemplo.com'),
    ('Jogador Exemplo A',  'jogador.a@exemplo.com'),
    ('Jogadora Exemplo B', 'jogadora.b@exemplo.com');

insert into campanhas (nome, descricao, mestre_id) values
    ('Colisão: Setor 7',
     'Campanha de exemplo para testes do sistema.',
     (select id from jogadores where email = 'mestre@exemplo.com'));

insert into campanha_jogadores (campanha_id, jogador_id) values
    ((select id from campanhas where nome = 'Colisão: Setor 7'),
     (select id from jogadores where email = 'jogador.a@exemplo.com')),
    ((select id from campanhas where nome = 'Colisão: Setor 7'),
     (select id from jogadores where email = 'jogadora.b@exemplo.com'));

insert into personagens
    (jogador_id, campanha_id, nome, conceito, especializacao, nivel,
     humanidade, intelecto, vigor, motricidade, pv_atual, rd,
     traje_nome, traje_rd, traje_penalidade, notas)
values
    ((select id from jogadores where email = 'jogador.a@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Helena Exemplo', 'Bióloga de campo (personagem fictício)', 'Biologia de campo', 3,
     85, 8, 4, 5, 22, 1,
     'Traje selado de campo', 1, '-1 em furtividade',
     'Ficha de exemplo para testes.'),
    ((select id from jogadores where email = 'jogadora.b@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Rafael Exemplo', 'Ex-militar (personagem fictício)', 'Combate tático', 2,
     100, 4, 8, 7, 42, 2,
     'Colete reforçado', 2, '-1 em agilidade',
     'Ficha de exemplo para testes.');

insert into armas (personagem_id, tipo, nome, dano, alcance, atributo, efeito) values
    ((select id from personagens where nome = 'Helena Exemplo'),
     'principal',   'Pistola de dardos', '1d6', 'Médio', 'MOT', 'Exemplo de efeito'),
    ((select id from personagens where nome = 'Helena Exemplo'),
     'secundaria',  'Faca de coleta',    '1d4', 'Corpo a corpo', 'VIG', null),
    ((select id from personagens where nome = 'Rafael Exemplo'),
     'principal',   'Rifle de patrulha', '2d6', 'Longo', 'MOT', 'Exemplo de efeito');

insert into inventario (personagem_id, posicao, item, marcado) values
    ((select id from personagens where nome = 'Helena Exemplo'), 1, 'Kit de amostras',  true),
    ((select id from personagens where nome = 'Helena Exemplo'), 2, 'Lanterna',         false),
    ((select id from personagens where nome = 'Helena Exemplo'), 3, 'Ração de campo',   false),
    ((select id from personagens where nome = 'Rafael Exemplo'), 1, 'Corda',            false),
    ((select id from personagens where nome = 'Rafael Exemplo'), 2, 'Kit de primeiros socorros', true);


-- =====================================================================
-- 8. CONSULTAS DE TESTE (listar dados)
-- Selecione uma consulta e clique em "Run" para ver o resultado.
-- =====================================================================

-- 8.1 Visão do mestre: todas as fichas de uma campanha, com o dono.
select c.nome   as campanha,
       j.nome   as jogador,
       p.nome   as personagem,
       p.nivel, p.pv_atual, p.pv_max, p.humanidade, p.friccao
from personagens p
join campanhas c on c.id = p.campanha_id
join jogadores j on j.id = p.jogador_id
where c.nome = 'Colisão: Setor 7'
order by p.nome;

-- 8.2 Uma ficha completa: o personagem com suas armas.
select p.nome as personagem, a.tipo, a.nome as arma, a.dano, a.alcance, a.atributo
from personagens p
join armas a on a.personagem_id = p.id
where p.nome = 'Helena Exemplo'
order by a.tipo;

-- 8.3 Inventário de um personagem.
select i.posicao, i.item, i.marcado
from inventario i
join personagens p on p.id = i.personagem_id
where p.nome = 'Rafael Exemplo'
order by i.posicao;