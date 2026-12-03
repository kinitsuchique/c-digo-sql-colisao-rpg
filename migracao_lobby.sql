-- =====================================================================
-- migracao_lobby.sql
-- Prepara o banco para o lobby: personagens isolados, armas pessoais,
-- código de convite das campanhas e as funções de entrar/sair/mover.
--
-- NÃO apaga nem cria tabelas e NÃO apaga fichas. Só:
--   * deixa a campanha do personagem opcional (personagem isolado);
--   * dá um dono (jogador_id) para as armas e deixa a campanha opcional;
--   * cria o código de convite das campanhas;
--   * troca as regras de acesso (RLS) e cria as funções do lobby.
-- Precisa do login já instalado (migracao_permissoes_campanha.sql).
-- Pode rodar mais de uma vez.
-- =====================================================================


-- =====================================================================
-- 0. CONFERÊNCIA: o login precisa estar instalado
-- =====================================================================
do $$
begin
    if not exists (select 1 from information_schema.columns
                   where table_schema = 'public' and table_name = 'jogadores'
                     and column_name = 'auth_id') then
        raise exception 'Rode antes o migracao_permissoes_campanha.sql (ele instala o login).';
    end if;
end $$;


-- =====================================================================
-- 1. CAMPANHAS: código de convite
-- O banco sorteia 6 letras/números para cada campanha (inclusive as que
-- já existem). O mestre passa o código para os jogadores entrarem.
-- =====================================================================
alter table campanhas
    add column if not exists codigo text unique
    default upper(substr(md5(random()::text), 1, 6));
update campanhas set codigo = upper(substr(md5(random()::text || id::text), 1, 6))
where codigo is null;
alter table campanhas alter column codigo set not null;


-- =====================================================================
-- 2. PERSONAGENS: podem ficar fora de campanha (isolados)
-- =====================================================================
-- 2.1 A campanha passa a ser opcional.
alter table personagens alter column campanha_id drop not null;

-- 2.2 O dono passa a apontar direto para jogadores (antes só passava pela
--     campanha). Se o jogador for apagado, as fichas dele vão junto.
alter table personagens drop constraint if exists personagens_jogador_id_fkey;
alter table personagens add constraint personagens_jogador_id_fkey
    foreign key (jogador_id) references jogadores (id) on delete cascade;

-- 2.3 Se o personagem está numa campanha, o dono precisa participar dela.
--     Antes, sair da campanha APAGAVA as fichas ("cascade"). Agora as fichas
--     só voltam a ficar isoladas ("set null" só na coluna campanha_id).
alter table personagens drop constraint if exists personagens_campanha_id_jogador_id_fkey;
alter table personagens add constraint personagens_campanha_id_jogador_id_fkey
    foreign key (campanha_id, jogador_id)
    references campanha_jogadores (campanha_id, jogador_id) on delete set null (campanha_id);


-- =====================================================================
-- 3. ARMAS: pessoais ou da campanha
-- =====================================================================
-- 3.1 Quem criou a arma. As armas que já existem ficam com o mestre da campanha.
alter table armas
    add column if not exists jogador_id bigint references jogadores (id) on delete cascade;
update armas a set jogador_id = c.mestre_id
from campanhas c
where c.id = a.campanha_id and a.jogador_id is null;
alter table armas alter column jogador_id set not null;

-- 3.2 A campanha passa a ser opcional: sem campanha = arma pessoal.
alter table armas alter column campanha_id drop not null;

-- 3.3 Não pode repetir nome entre as armas pessoais de um mesmo jogador.
create unique index if not exists armas_pessoais_nome
    on armas (jogador_id, nome) where campanha_id is null;


-- =====================================================================
-- 4. PERMISSÕES (RLS): CADA UM VÊ SÓ O QUE PODE
-- O Supabase protege as tabelas com "Row Level Security": cada linha só
-- aparece para quem passa na regra (policy). Quem não fez login não vê nada.
--
-- REGRAS
--   * Personagem: o dono vê e edita. Se estiver numa campanha, o mestre
--     dela também vê e edita. Personagem isolado (sem campanha): só o dono.
--   * Colegas: o jogador vê só o NOME dos outros personagens da campanha,
--     pela função personagens_da_campanha (seção 4.3).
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


-- 4.1 FUNÇÕES AUXILIARES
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


-- 4.2 REGRAS (POLICIES)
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
-- (Jogador novo é criado pelo gatilho do cadastro.)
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
-- entrar_na_campanha e sair_da_campanha (seção 4.3).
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


-- 4.3 FUNÇÕES DO LOBBY (a página chama com sb.rpc('nome', {...}))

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