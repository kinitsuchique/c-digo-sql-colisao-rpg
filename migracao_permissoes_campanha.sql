-- =====================================================================
-- migracao_permissoes_campanha.sql
-- Aplica as regras de acesso por jogador e mestre SEM apagar nada.
-- Não cria nem apaga tabelas e não mexe nos dados: só troca as regras
-- (RLS) e cria funções auxiliares.
-- Use se o banco já está rodando com o setup_supabase.sql e vocês não
-- querem rodar o script todo de novo. Pode rodar mais de uma vez.
-- Precisa do login já instalado (coluna jogadores.auth_id).
-- Substitui o migracao_login_permissoes.sql.
-- =====================================================================


-- =====================================================================
-- 7.1 PERMISSÕES (RLS): CADA UM VÊ SÓ O QUE PODE
-- O Supabase protege as tabelas com "Row Level Security": cada linha só
-- aparece para quem passa na regra (policy). Quem não fez login não vê nada.
--
-- REGRAS
--   * Jogador: vê e edita só os PRÓPRIOS personagens (ficha completa).
--   * Mestre:  vê e edita TODAS as fichas das campanhas que ele mestra.
--   * Colegas: o jogador vê só o NOME dos outros personagens da mesma
--     campanha, pela função personagens_da_campanha (seção 7.1.3).
--   * Armas da campanha: quem participa da campanha vê e edita.
--   * Campanhas e participantes: só o mestre altera.
--
-- Obs.: o Table Editor do painel do Supabase ignora essas regras, então
-- é por lá que o mestre cria campanhas e adiciona jogadores.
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
-- mesma consulta, então o banco pode reaproveitar.
-- auth.uid() é do Supabase: devolve o id da conta que está logada.

-- Qual é o meu id na tabela jogadores?
create or replace function public.meu_jogador_id()
returns bigint language sql stable security definer set search_path = ''
as $$
    select id from public.jogadores where auth_id = auth.uid();
$$;

-- Eu sou o mestre desta campanha?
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


-- 7.1.2 REGRAS (POLICIES)
-- Primeiro apaga as regras antigas destas tabelas (as do protótipo e as
-- desta seção), para o script poder rodar de novo.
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

-- campanha_jogadores: vejo os participantes das minhas campanhas;
-- só o mestre coloca e tira jogadores.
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

-- inventario e personagem_armas: seguem a regra do personagem.
create policy "dono_ou_mestre" on inventario for all to authenticated
    using (public.posso_ver_personagem(personagem_id))
    with check (public.posso_ver_personagem(personagem_id));
create policy "dono_ou_mestre" on personagem_armas for all to authenticated
    using (public.posso_ver_personagem(personagem_id))
    with check (public.posso_ver_personagem(personagem_id));

-- armas: o catálogo é de quem participa da campanha.
create policy "participantes" on armas for all to authenticated
    using (public.participo(campanha_id)) with check (public.participo(campanha_id));


-- 7.1.3 NOMES DOS PERSONAGENS DA CAMPANHA
-- O RLS libera ou esconde a LINHA inteira, não dá para mostrar só uma
-- coluna. Por isso esta função devolve apenas o NOME dos personagens de
-- uma campanha, e só para quem participa dela. A página chama com
-- sb.rpc('personagens_da_campanha', {p_campanha: id}).
-- "meu" diz quais personagens são de quem chamou.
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

-- Só quem tem login pode chamar a função.
revoke execute on function public.personagens_da_campanha(bigint) from public, anon;
grant  execute on function public.personagens_da_campanha(bigint) to authenticated;


-- =====================================================================
-- FOTOS (Storage)
-- =====================================================================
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