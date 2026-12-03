-- =====================================================================
-- 1. iniciamos o código com drop para excluir tabelas e dados indesejados no banco e evitar conflito  futuros
-- =====================================================================
drop table if exists inventario          cascade;
drop table if exists personagem_armas    cascade;
drop table if exists armas               cascade;
drop table if exists personagens         cascade;
drop table if exists campanha_jogadores  cascade;
drop table if exists campanhas           cascade;
drop table if exists jogadores           cascade;


-- =====================================================================
--2. iniciamos a criação da tabela players com o create, e fazemos a definição dos dados/linhas
-- =====================================================================
create table jogadores (
    id          bigint generated always as identity primary key,
    nome        text        not null,
    email       text        not null unique,   -- não pode repetir
    -- LOGIN: liga o jogador à conta dele no Supabase Auth (tabela auth.users).
    -- A senha NÃO fica aqui: o Supabase guarda ela criptografada em auth.users.
    -- "unique": uma conta só pode estar ligada a um jogador.
    -- "on delete set null": se a conta for apagada, o jogador e as fichas continuam.
    auth_id     uuid        unique references auth.users (id) on delete set null,
    criado_em   timestamptz not null default now()
);


-- =====================================================================
-- 2.1 CADASTRO AUTOMÁTICO: função + gatilho (trigger)
-- Quando alguém cria conta na página (e-mail e senha), o Supabase grava a
-- conta em auth.users. O gatilho abaixo roda logo depois e:
--   * se já existe jogador com o mesmo e-mail -> só liga o jogador à conta;
--   * se não existe -> cria o jogador com o nome digitado no cadastro.
-- "security definer": roda com permissão do dono do banco, porque quem
-- está se cadastrando ainda não tem login.
-- "set search_path = ''": boa prática de segurança; por isso as tabelas
-- aparecem com o esquema na frente (public.jogadores).
-- "create or replace" e "drop trigger if exists" deixam o script rodar de novo.
-- =====================================================================
create or replace function public.vincular_jogador()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
    insert into public.jogadores (nome, email, auth_id)
    values (
        -- nome digitado no cadastro; se vier vazio, usa o começo do e-mail
        coalesce(nullif(trim(new.raw_user_meta_data ->> 'nome'), ''),
                 split_part(new.email, '@', 1)),
        lower(new.email),
        new.id
    )
    on conflict (email) do update set auth_id = excluded.auth_id;
    return new;
end;
$$;

drop trigger if exists ao_criar_conta on auth.users;
create trigger ao_criar_conta
    after insert on auth.users
    for each row execute function public.vincular_jogador();


-- =====================================================================
-- 3. criamos a tabela de campanhas aonde serão  armazenadas os dados dos players e dados referentes a campnah.
-- =====================================================================
create table campanhas (
    id          bigint generated always as identity primary key,
    nome        text        not null,
    descricao   text,
    mestre_id   bigint      not null references jogadores (id) on delete restrict,
    -- código de convite: o mestre passa para os jogadores entrarem na campanha.
    -- O banco sorteia 6 letras/números sozinho quando a campanha é criada.
    codigo      text        not null unique default upper(substr(md5(random()::text), 1, 6)),
    criado_em   timestamptz not null default now()
);


-- =====================================================================
-- 4. criamos a tabela campanha_jogadores que tem a função de ser a tabela de ligação entre a campanha e os jogadores
-- =====================================================================
create table campanha_jogadores (
    campanha_id bigint      not null references campanhas (id) on delete cascade,
    jogador_id  bigint      not null references jogadores (id) on delete cascade,
    entrou_em   timestamptz not null default now(),
    primary key (campanha_id, jogador_id)
);


-- =====================================================================
-- 5. aqui criamos a tabela de personagens, aonde vai ser criado cada personagem das campanhas
-- =====================================================================
create table personagens (
    id              bigint generated always as identity primary key,
    jogador_id      bigint  not null references jogadores (id) on delete cascade,
    campanha_id     bigint,                     -- vazio = personagem isolado (fora de campanha)

    nome            text    not null,
    conceito        text,                       -- conceito / passado
    especializacao  text,
    nivel           int     not null default 1
                    check (nivel between 1 and 10),

    -- Foto do personagem: o ARQUIVO fica no Storage (bucket "fotos-personagens");
    -- aqui guardamos só o endereço (URL) dele. Opcional.
    foto_url        text,

    -- Humanidade começa em 100% e muda de 5 em 5%
    humanidade      int     not null default 100
                    check (humanidade between 0 and 100 and humanidade % 5 = 0),

    -- Fricção começa em 0% e sobe de 5 em 5%, sem depender da Humanidade
    friccao         int     not null default 0
                    check (friccao between 0 and 100 and friccao % 5 = 0),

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

    -- Se estiver numa campanha, o dono precisa participar dela.
    -- "on delete set null (campanha_id)": se o jogador sair da campanha (ou ela
    -- for apagada), o personagem NÃO é apagado: só volta a ficar isolado.
    foreign key (campanha_id, jogador_id)
        references campanha_jogadores (campanha_id, jogador_id) on delete set null (campanha_id)
);


-- =====================================================================
-- 6. criamos a tabela de armas, aonde vamos armazenar as armas, com seus nomes, danos e alcance.
-- =====================================================================
-- Toda arma tem quem criou (jogador_id). Se tiver campanha, é do catálogo
-- da campanha; se a campanha ficar vazia, é uma arma pessoal do jogador.
create table armas (
    id              bigint generated always as identity primary key,
    jogador_id      bigint  not null references jogadores (id) on delete cascade,
    campanha_id     bigint  references campanhas (id) on delete cascade,   -- vazio = arma pessoal
    nome            text    not null,
    dano            text,
    alcance         text,
    atributo        text    check (atributo in ('MOT', 'VIG', 'INT')),
    efeito          text,
    criado_em       timestamptz not null default now(),
    unique (campanha_id, nome)
);

-- Também não pode repetir nome entre as armas pessoais de um mesmo jogador.
create unique index armas_pessoais_nome on armas (jogador_id, nome) where campanha_id is null;


-- =====================================================================
-- 6.1 criamos uma tabela de relação para os personagens e as armas.
-- =====================================================================
create table personagem_armas (
    personagem_id   bigint  not null references personagens (id) on delete cascade,
    slot            text    not null check (slot in ('principal', 'secundaria')),
    arma_id         bigint  not null references armas (id) on delete cascade,
    primary key (personagem_id, slot)
);


-- =====================================================================
-- 7. criamos a tabela de inventário aonde os itens e as posições são definidas dentro do inventário do personagen através do id.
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
-- 7.1 PERMISSÕES (RLS): CADA UM VÊ SÓ O QUE PODE
-- O Supabase protege as tabelas com "Row Level Security": cada linha só
-- aparece para quem passa na regra (policy). Quem não fez login não vê nada.
--
-- REGRAS
--   * Personagem: o dono vê e edita. Se estiver numa campanha, o mestre
--     dela também vê e edita. Personagem isolado (sem campanha): só o dono.
--   * Colegas: o jogador vê só o NOME dos outros personagens da campanha,
--     pela função personagens_da_campanha (seção 7.1.3).
--   * Armas pessoais (sem campanha): só quem criou vê e edita.
--   * Armas da campanha: quem participa vê; quem criou e o mestre editam.
--   * Campanhas: qualquer um cria e vira o mestre. Para entrar, usa o
--     código de convite (função entrar_na_campanha). Para sair, a função
--     sair_da_campanha (os personagens voltam a ficar isolados).
--
-- Obs.: o Table Editor do painel do Supabase ignora essas regras.
-- =====================================================================
alter table jogadores          enable row level security;
alter table campanhas          enable row level security;
alter table campanha_jogadores enable row level security;
alter table personagens        enable row level security;
alter table armas              enable row level security;
alter table inventario         enable row level security;
alter table personagem_armas   enable row level security;


-- 7.1.1 FUNÇÕES AUXILIARES
-- Perguntas que as regras fazem o tempo todo. "security definer" deixa a
-- função olhar as tabelas sem cair nas próprias regras (senão uma regra
-- chamaria a outra sem parar). "stable": a resposta não muda dentro da
-- mesma consulta. auth.uid() é do Supabase: o id da conta logada.

-- Qual é o meu id na tabela jogadores?
create or replace function public.meu_jogador_id()
returns bigint language sql stable security definer set search_path = ''
as $$
    select id from public.jogadores where auth_id = auth.uid();
$$;

-- Eu sou o mestre desta campanha? (campanha vazia = não)
create or replace function public.sou_mestre(p_campanha bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.campanhas
                   where id = p_campanha and mestre_id = public.meu_jogador_id());
$$;

-- Eu participo desta campanha (como jogador ou como mestre)?
create or replace function public.participo(p_campanha bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select public.sou_mestre(p_campanha)
        or exists (select 1 from public.campanha_jogadores
                   where campanha_id = p_campanha and jogador_id = public.meu_jogador_id());
$$;

-- Posso ver a ficha completa deste personagem? (sou o dono ou o mestre)
create or replace function public.posso_ver_personagem(p_personagem bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.personagens p
                   where p.id = p_personagem
                     and (p.jogador_id = public.meu_jogador_id() or public.sou_mestre(p.campanha_id)));
$$;

-- Este jogador sou eu ou está em alguma campanha comigo?
create or replace function public.divide_campanha(p_jogador bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select p_jogador = public.meu_jogador_id()
        or exists (select 1 from public.campanha_jogadores cj
                   where cj.jogador_id = p_jogador and public.participo(cj.campanha_id))
        or exists (select 1 from public.campanhas c
                   where c.mestre_id = p_jogador and public.participo(c.id));
$$;

-- Este personagem pode usar esta arma?
-- Pode se a arma for pessoal do dono do personagem, ou se for da mesma
-- campanha em que o personagem está.
create or replace function public.arma_permitida(p_personagem bigint, p_arma bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.personagens p
                   join public.armas a on a.id = p_arma
                   where p.id = p_personagem
                     and ((a.campanha_id is null and a.jogador_id = p.jogador_id)
                       or (a.campanha_id is not null and a.campanha_id = p.campanha_id)));
$$;

-- Esta arma está na ficha de algum personagem que eu posso ver?
-- (assim o mestre enxerga a arma pessoal que o jogador colocou na ficha)
create or replace function public.arma_em_ficha_visivel(p_arma bigint)
returns boolean language sql stable security definer set search_path = ''
as $$
    select exists (select 1 from public.personagem_armas pa
                   where pa.arma_id = p_arma and public.posso_ver_personagem(pa.personagem_id));
$$;


-- 7.1.2 REGRAS (POLICIES)
-- Primeiro apaga as regras antigas destas tabelas, para o script poder
-- rodar de novo.
do $$
declare r record;
begin
    for r in select policyname, tablename from pg_policies
             where schemaname = 'public'
               and tablename in ('jogadores', 'campanhas', 'campanha_jogadores', 'personagens',
                                 'armas', 'inventario', 'personagem_armas')
    loop
        execute format('drop policy %I on public.%I', r.policyname, r.tablename);
    end loop;
end $$;

-- jogadores: vejo a mim e a quem está em campanha comigo; só altero a mim.
-- (Jogador novo é criado pelo gatilho do cadastro, seção 2.1.)
create policy "ver_colegas"  on jogadores for select to authenticated
    using (public.divide_campanha(id));
create policy "editar_a_mim" on jogadores for update to authenticated
    using (auth_id = auth.uid()) with check (auth_id = auth.uid());

-- campanhas: vejo as que participo; crio sendo eu o mestre; só o mestre altera.
create policy "ver_minhas"    on campanhas for select to authenticated
    using (public.participo(id));
create policy "criar_mestre"  on campanhas for insert to authenticated
    with check (mestre_id = public.meu_jogador_id());
create policy "mestre_altera" on campanhas for update to authenticated
    using (public.sou_mestre(id)) with check (mestre_id = public.meu_jogador_id());
create policy "mestre_apaga"  on campanhas for delete to authenticated
    using (public.sou_mestre(id));

-- campanha_jogadores: vejo os participantes das minhas campanhas.
-- O mestre coloca e tira jogadores. O jogador entra e sai pelas funções
-- entrar_na_campanha e sair_da_campanha (seção 7.1.3).
create policy "ver_participantes" on campanha_jogadores for select to authenticated
    using (public.participo(campanha_id));
create policy "mestre_adiciona"   on campanha_jogadores for insert to authenticated
    with check (public.sou_mestre(campanha_id));
create policy "mestre_remove"     on campanha_jogadores for delete to authenticated
    using (public.sou_mestre(campanha_id));

-- personagens: a ficha completa só para o dono e para o mestre da campanha.
create policy "dono_ou_mestre" on personagens for all to authenticated
    using      (jogador_id = public.meu_jogador_id() or public.sou_mestre(campanha_id))
    with check (jogador_id = public.meu_jogador_id() or public.sou_mestre(campanha_id));

-- inventario: segue a regra do personagem.
create policy "dono_ou_mestre" on inventario for all to authenticated
    using (public.posso_ver_personagem(personagem_id))
    with check (public.posso_ver_personagem(personagem_id));

-- personagem_armas: segue a regra do personagem, e a arma precisa ser
-- permitida para ele (pessoal do dono ou da mesma campanha).
create policy "dono_ou_mestre" on personagem_armas for all to authenticated
    using (public.posso_ver_personagem(personagem_id))
    with check (public.posso_ver_personagem(personagem_id)
                and public.arma_permitida(personagem_id, arma_id));

-- armas
create policy "ver_armas"    on armas for select to authenticated
    using (jogador_id = public.meu_jogador_id()
           or (campanha_id is not null and public.participo(campanha_id))
           or public.arma_em_ficha_visivel(id));
create policy "criar_armas"  on armas for insert to authenticated
    with check (jogador_id = public.meu_jogador_id()
                and (campanha_id is null or public.participo(campanha_id)));
create policy "editar_armas" on armas for update to authenticated
    using ((jogador_id = public.meu_jogador_id() or public.sou_mestre(campanha_id)))
    with check ((jogador_id = public.meu_jogador_id() or public.sou_mestre(campanha_id))
                and (campanha_id is null or public.participo(campanha_id)));
create policy "apagar_armas" on armas for delete to authenticated
    using (jogador_id = public.meu_jogador_id() or public.sou_mestre(campanha_id));


-- 7.1.3 FUNÇÕES DO LOBBY (a página chama com sb.rpc('nome', {...}))

-- Nomes dos personagens de uma campanha, só para quem participa dela.
-- O RLS libera ou esconde a LINHA inteira, não dá para mostrar só uma
-- coluna; por isso esta função devolve apenas id, nome e se é meu.
create or replace function public.personagens_da_campanha(p_campanha bigint)
returns table (id bigint, nome text, meu boolean)
language sql stable security definer set search_path = ''
as $$
    select p.id, p.nome, p.jogador_id = public.meu_jogador_id()
    from public.personagens p
    where p.campanha_id = p_campanha
      and public.participo(p_campanha)
    order by p.nome;
$$;

-- Entrar numa campanha com o código de convite. Devolve o nome dela.
create or replace function public.entrar_na_campanha(p_codigo text)
returns text language plpgsql security definer set search_path = ''
as $$
declare
    v_eu   bigint := public.meu_jogador_id();
    v_id   bigint;
    v_nome text;
begin
    if v_eu is null then
        raise exception 'Faça login para entrar numa campanha.';
    end if;
    select c.id, c.nome into v_id, v_nome
    from public.campanhas c
    where upper(c.codigo) = upper(trim(p_codigo));
    if v_id is null then
        raise exception 'Nenhuma campanha com o código "%". Confira com o mestre.', trim(p_codigo);
    end if;
    insert into public.campanha_jogadores (campanha_id, jogador_id)
    values (v_id, v_eu)
    on conflict do nothing;
    return v_nome;
end;
$$;

-- Levar um personagem meu para uma campanha (ou tirar dela, com campanha vazia).
-- As armas da campanha antiga saem da ficha; as armas pessoais ficam.
create or replace function public.mover_personagem(p_personagem bigint, p_campanha bigint)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_eu   bigint := public.meu_jogador_id();
    v_dono bigint;
begin
    select jogador_id into v_dono from public.personagens where id = p_personagem;
    if v_dono is null or v_dono is distinct from v_eu then
        raise exception 'Só o dono pode mudar o personagem de campanha.';
    end if;
    if p_campanha is not null and not exists (
        select 1 from public.campanha_jogadores
        where campanha_id = p_campanha and jogador_id = v_eu) then
        raise exception 'Você precisa ser jogador dessa campanha para levar o personagem para ela.';
    end if;
    update public.personagens set campanha_id = p_campanha where id = p_personagem;
    delete from public.personagem_armas pa
    using public.armas a
    where pa.personagem_id = p_personagem
      and a.id = pa.arma_id
      and a.campanha_id is not null
      and a.campanha_id is distinct from p_campanha;
end;
$$;

-- Sair de uma campanha: meus personagens dela voltam a ficar isolados
-- (sem as armas da campanha) e eu deixo de participar.
create or replace function public.sair_da_campanha(p_campanha bigint)
returns void language plpgsql security definer set search_path = ''
as $$
declare
    v_eu bigint := public.meu_jogador_id();
begin
    delete from public.personagem_armas pa
    using public.personagens p, public.armas a
    where pa.personagem_id = p.id
      and a.id = pa.arma_id
      and p.jogador_id = v_eu
      and p.campanha_id = p_campanha
      and a.campanha_id = p_campanha;
    update public.personagens set campanha_id = null
    where jogador_id = v_eu and campanha_id = p_campanha;
    delete from public.campanha_jogadores
    where campanha_id = p_campanha and jogador_id = v_eu;
end;
$$;

-- Só quem tem login pode chamar as funções do lobby.
revoke execute on function public.personagens_da_campanha(bigint)  from public, anon;
revoke execute on function public.entrar_na_campanha(text)          from public, anon;
revoke execute on function public.mover_personagem(bigint, bigint)  from public, anon;
revoke execute on function public.sair_da_campanha(bigint)          from public, anon;
grant  execute on function public.personagens_da_campanha(bigint)  to authenticated;
grant  execute on function public.entrar_na_campanha(text)          to authenticated;
grant  execute on function public.mover_personagem(bigint, bigint)  to authenticated;
grant  execute on function public.sair_da_campanha(bigint)          to authenticated;


-- =====================================================================
-- 7.2 FOTOS DOS PERSONAGENS (Supabase Storage)
-- O Storage guarda ARQUIVOS (imagens) em "buckets", que funcionam como
-- pastas. Aqui criamos o bucket "fotos-personagens":
--   public = true            -> a página mostra a imagem pelo endereço (URL)
--   file_size_limit          -> no máximo 20 MB por imagem (20971520 bytes)
--   allowed_mime_types       -> só JPG, PNG e WEBP
-- "on conflict ... do update" deixa o script poder rodar de novo sem erro.
-- =====================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos-personagens', 'fotos-personagens', true, 20971520,
        array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
    set public             = excluded.public,
        file_size_limit    = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;

-- Permissões do bucket:
-- qualquer um VÊ as fotos (a página mostra a imagem pelo endereço),
-- mas só quem fez login envia, troca e apaga.
-- (O "drop policy if exists" evita erro ao rodar o script mais de uma vez.)
drop policy if exists "prototipo_fotos_ler"    on storage.objects;
drop policy if exists "prototipo_fotos_enviar" on storage.objects;
drop policy if exists "prototipo_fotos_trocar" on storage.objects;
drop policy if exists "prototipo_fotos_apagar" on storage.objects;

create policy "prototipo_fotos_ler"    on storage.objects for select to anon, authenticated
    using (bucket_id = 'fotos-personagens');
create policy "prototipo_fotos_enviar" on storage.objects for insert to authenticated
    with check (bucket_id = 'fotos-personagens');
create policy "prototipo_fotos_trocar" on storage.objects for update to authenticated
    using (bucket_id = 'fotos-personagens') with check (bucket_id = 'fotos-personagens');
create policy "prototipo_fotos_apagar" on storage.objects for delete to authenticated
    using (bucket_id = 'fotos-personagens');


-- =====================================================================
-- 8. DADOS FICTÍCIOS DE EXEMPLO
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
     humanidade, friccao, intelecto, vigor, motricidade, pv_atual, rd,
     traje_nome, traje_rd, traje_penalidade, notas)
values
    ((select id from jogadores where email = 'jogador.a@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Helena Exemplo', 'Bióloga de campo (personagem fictício)', 'Biologia de campo', 3,
     85, 10, 8, 4, 5, 22, 1,
     'Traje selado de campo', 1, '-1 em furtividade',
     'Ficha de exemplo para testes.'),
    ((select id from jogadores where email = 'jogadora.b@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Rafael Exemplo', 'Ex-militar (personagem fictício)', 'Combate tático', 2,
     100, 0, 4, 8, 7, 42, 2,
     'Colete reforçado', 2, '-1 em agilidade',
     'Ficha de exemplo para testes.');

-- Catálogo de armas da campanha (criadas pelo mestre)
insert into armas (jogador_id, campanha_id, nome, dano, alcance, atributo, efeito) values
    ((select id from jogadores where email = 'mestre@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Pistola de dardos', '1d6', 'Médio',         'MOT', 'Exemplo de efeito'),
    ((select id from jogadores where email = 'mestre@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Faca de coleta',    '1d4', 'Corpo a corpo', 'VIG', null),
    ((select id from jogadores where email = 'mestre@exemplo.com'),
     (select id from campanhas where nome = 'Colisão: Setor 7'),
     'Rifle de patrulha', '2d6', 'Longo',         'MOT', 'Exemplo de efeito');

-- Arma pessoal (sem campanha) e personagem isolado, de exemplo
insert into armas (jogador_id, campanha_id, nome, dano, alcance, atributo, efeito) values
    ((select id from jogadores where email = 'jogador.a@exemplo.com'), null,
     'Pé de cabra', '1d6', 'Corpo a corpo', 'VIG', 'Também serve para abrir portas emperradas');

insert into personagens (jogador_id, campanha_id, nome, conceito, nivel, intelecto, vigor, motricidade, pv_atual)
values ((select id from jogadores where email = 'jogador.a@exemplo.com'), null,
        'Lia Exemplo', 'Personagem isolado, ainda sem campanha (fictício)', 1, 3, 3, 4, 22);

-- Quem leva qual arma, em qual espaço da ficha
insert into personagem_armas (personagem_id, slot, arma_id) values
    ((select id from personagens where nome = 'Helena Exemplo'), 'principal',
     (select id from armas where nome = 'Pistola de dardos')),
    ((select id from personagens where nome = 'Helena Exemplo'), 'secundaria',
     (select id from armas where nome = 'Faca de coleta')),
    ((select id from personagens where nome = 'Rafael Exemplo'), 'principal',
     (select id from armas where nome = 'Rifle de patrulha'));

insert into inventario (personagem_id, posicao, item, marcado) values
    ((select id from personagens where nome = 'Helena Exemplo'), 1, 'Kit de amostras',  true),
    ((select id from personagens where nome = 'Helena Exemplo'), 2, 'Lanterna',         false),
    ((select id from personagens where nome = 'Helena Exemplo'), 3, 'Ração de campo',   false),
    ((select id from personagens where nome = 'Rafael Exemplo'), 1, 'Corda',            false),
    ((select id from personagens where nome = 'Rafael Exemplo'), 2, 'Kit de primeiros socorros', true);


-- =====================================================================
-- 8.1 RELIGAR AS CONTAS QUE JÁ EXISTEM
-- O começo do script apaga a tabela jogadores, mas as contas de login
-- (auth.users) continuam no Supabase. Aqui cada conta volta a ter o seu
-- jogador: liga pelo e-mail se ele já existe, ou cria o jogador se não existe.
-- =====================================================================
insert into jogadores (nome, email, auth_id)
select coalesce(nullif(trim(u.raw_user_meta_data ->> 'nome'), ''),
                split_part(u.email, '@', 1)),
       lower(u.email),
       u.id
from auth.users u
where u.email is not null
on conflict (email) do update set auth_id = excluded.auth_id;


-- =====================================================================
-- 9. CONSULTAS DE TESTE (listar dados)
-- Selecione uma consulta e clique em "Run" para ver o resultado.
-- =====================================================================

-- 9.1 Visão do mestre: todas as fichas de uma campanha, com o dono.
select c.nome   as campanha,
       j.nome   as jogador,
       p.nome   as personagem,
       p.nivel, p.pv_atual, p.pv_max, p.humanidade, p.friccao
from personagens p
join campanhas c on c.id = p.campanha_id
join jogadores j on j.id = p.jogador_id
where c.nome = 'Colisão: Setor 7'
order by p.nome;

-- 9.2 Uma ficha completa: o personagem com as armas que ele leva
-- (passa pela tabela de ligação personagem_armas).
select p.nome as personagem, pa.slot, a.nome as arma, a.dano, a.alcance, a.atributo
from personagens p
join personagem_armas pa on pa.personagem_id = p.id
join armas a             on a.id = pa.arma_id
where p.nome = 'Helena Exemplo'
order by pa.slot;

-- 9.3 Inventário de um personagem.
select i.posicao, i.item, i.marcado
from inventario i
join personagens p on p.id = i.personagem_id
where p.nome = 'Rafael Exemplo'
order by i.posicao;

-- 9.4 Catálogo da campanha: cada arma e quantos personagens a usam.
select a.nome as arma, a.dano, a.alcance, a.atributo,
       count(pa.personagem_id) as personagens_usando
from armas a
join campanhas c on c.id = a.campanha_id
left join personagem_armas pa on pa.arma_id = a.id
where c.nome = 'Colisão: Setor 7'
group by a.id, a.nome, a.dano, a.alcance, a.atributo
order by a.nome;

-- 9.5 Login: quais jogadores já têm conta ligada.
select j.id, j.nome, j.email, j.auth_id is not null as tem_login
from jogadores j
order by j.id;

-- 9.6 Personagens isolados (fora de campanha) e o dono.
select p.nome as personagem, j.nome as jogador
from personagens p
join jogadores j on j.id = p.jogador_id
where p.campanha_id is null;

-- 9.7 Armas pessoais de cada jogador.
select j.nome as jogador, a.nome as arma, a.dano, a.alcance, a.atributo
from armas a
join jogadores j on j.id = a.jogador_id
where a.campanha_id is null
order by j.nome, a.nome;

-- 9.8 Códigos de convite das campanhas.
select nome, codigo from campanhas order by nome;