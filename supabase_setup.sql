-- Banco Imobiliário Online — estrutura inicial do Supabase
-- Execute este arquivo inteiro em Supabase > SQL Editor > New query.
-- O arquivo usa Supabase Auth + PostgreSQL + Realtime.

create schema if not exists private;

-- 1) Perfil permanente: permanece mesmo quando uma partida termina.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Jogador',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function private.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    left(coalesce(nullif(new.raw_user_meta_data ->> 'display_name', ''), split_part(coalesce(new.email, 'Jogador'), '@', 1)), 40)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

 drop trigger if exists on_auth_user_created_profile on auth.users;
 create trigger on_auth_user_created_profile
 after insert on auth.users
 for each row execute function private.handle_new_user();

-- 2) Salas: uma sala representa uma partida. Uma nova partida cria uma nova sala.
create table if not exists public.rooms (
  id uuid primary key default gen_random_uuid(),
  room_code text not null unique check (room_code ~ '^[A-Z0-9]{6}$'),
  host_id uuid not null references auth.users(id) on delete restrict,
  status text not null default 'lobby' check (status in ('lobby', 'playing', 'finished')),
  state jsonb,
  revision bigint not null default 0,
  winner_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz
);

-- Participantes da sala. Esta tabela guarda a lista de jogadores e permite
-- que eles continuem consultando o resultado depois que os dados ativos forem limpos.
create table if not exists public.room_members (
  room_id uuid not null references public.rooms(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 40),
  seat smallint not null check (seat between 0 and 5),
  is_host boolean not null default false,
  joined_at timestamptz not null default now(),
  primary key (room_id, user_id),
  unique (room_id, seat)
);
create index if not exists room_members_user_id_idx on public.room_members(user_id);

-- 3) Estado ativo em tabelas próprias: dinheiro, posição, cartas e falência.
-- Esses dados são apagados no instante em que a partida termina.
create table if not exists public.match_players (
  room_id uuid not null references public.rooms(id) on delete cascade,
  player_key text not null,
  user_id uuid references auth.users(id) on delete set null,
  display_name text not null,
  seat smallint not null,
  is_bot boolean not null default false,
  money bigint not null default 2558000 check (money >= 0),
  board_position smallint not null default 0 check (board_position between 0 and 39),
  jail_turns smallint not null default 0,
  skip_turns smallint not null default 0,
  habeas_cards smallint not null default 0,
  free_buy_cards smallint not null default 0,
  is_bankrupt boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (room_id, player_key),
  unique (room_id, seat)
);

-- Uma linha por propriedade comprada. building_level 0-3 = casas; 4 = hotel.
create table if not exists public.room_properties (
  room_id uuid not null references public.rooms(id) on delete cascade,
  square_index smallint not null check (square_index between 0 and 39),
  owner_player_key text not null,
  building_level smallint not null default 0 check (building_level between 0 and 4),
  updated_at timestamptz not null default now(),
  primary key (room_id, square_index),
  foreign key (room_id, owner_player_key)
    references public.match_players(room_id, player_key) on delete cascade
);

-- Histórico de entradas e saídas de dinheiro durante a partida.
create table if not exists public.room_transactions (
  room_id uuid not null references public.rooms(id) on delete cascade,
  entry_index smallint not null check (entry_index between 0 and 39),
  player_key text not null,
  player_name text not null,
  amount bigint not null,
  description text not null,
  created_at timestamptz not null default now(),
  primary key (room_id, entry_index),
  foreign key (room_id, player_key)
    references public.match_players(room_id, player_key) on delete cascade
);

-- Resumo permanente do resultado. O estado financeiro/propriedades ativo não fica aqui.
create table if not exists public.match_history (
  id bigint generated always as identity primary key,
  room_id uuid not null unique references public.rooms(id) on delete cascade,
  room_code text not null,
  winner_name text not null,
  participants jsonb not null default '[]'::jsonb,
  finished_at timestamptz not null default now()
);

-- 4) Função interna usada pelas políticas RLS para identificar membros de uma sala.
create or replace function private.is_room_member(p_room_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.room_members rm
    where rm.room_id = p_room_id
      and rm.user_id = (select auth.uid())
  );
$$;

revoke all on function private.is_room_member(uuid) from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.is_room_member(uuid) to authenticated;

-- 5) Criar sala e registrar o anfitrião. O código tem 6 caracteres.
create or replace function public.create_room(p_display_name text)
returns table(room_id uuid, room_code text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room_id uuid;
  v_code text;
  v_name text;
  v_attempt integer := 0;
begin
  if (select auth.uid()) is null then
    raise exception 'Você precisa entrar na sua conta para criar uma sala.';
  end if;
  v_name := left(trim(coalesce(p_display_name, 'Jogador')), 40);
  if v_name = '' then v_name := 'Jogador'; end if;

  loop
    v_code := upper(substr(md5(random()::text || clock_timestamp()::text || (select auth.uid())::text), 1, 6));
    begin
      insert into public.rooms(room_code, host_id)
      values (v_code, (select auth.uid()))
      returning id into v_room_id;
      exit;
    exception when unique_violation then
      v_attempt := v_attempt + 1;
      if v_attempt >= 10 then raise exception 'Não foi possível gerar um código de sala. Tente novamente.'; end if;
    end;
  end loop;

  insert into public.room_members(room_id, user_id, display_name, seat, is_host)
  values (v_room_id, (select auth.uid()), v_name, 0, true);

  insert into public.profiles(id, display_name)
  values ((select auth.uid()), v_name)
  on conflict (id) do update set display_name = excluded.display_name, updated_at = now();

  return query select v_room_id, v_code;
end;
$$;

-- 6) Entrar numa sala. Um participante que já está na sala pode reconectar
-- mesmo depois do início; novos participantes só entram no lobby.
create or replace function public.join_room(p_room_code text, p_display_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_name text;
  v_seat integer;
  v_exists boolean;
begin
  if (select auth.uid()) is null then
    raise exception 'Você precisa entrar na sua conta para entrar numa sala.';
  end if;

  select * into v_room
  from public.rooms
  where room_code = upper(trim(p_room_code))
  for update;

  if not found then raise exception 'Sala não encontrada.'; end if;
  v_name := left(trim(coalesce(p_display_name, 'Jogador')), 40);
  if v_name = '' then v_name := 'Jogador'; end if;

  select exists (
    select 1 from public.room_members
    where room_id = v_room.id and user_id = (select auth.uid())
  ) into v_exists;

  if not v_exists then
    if v_room.status <> 'lobby' then raise exception 'Esta partida já começou. Somente participantes podem reconectar.'; end if;
    select count(*) into v_seat from public.room_members where room_id = v_room.id;
    if v_seat >= 6 then raise exception 'A sala já está cheia (máximo de 6 jogadores).'; end if;
    insert into public.room_members(room_id, user_id, display_name, seat, is_host)
    values (v_room.id, (select auth.uid()), v_name, v_seat, false);
  end if;

  insert into public.profiles(id, display_name)
  values ((select auth.uid()), v_name)
  on conflict (id) do update set display_name = excluded.display_name, updated_at = now();

  return v_room.id;
end;
$$;

-- 7) Salvar o estado inteiro da partida de forma atômica.
-- A função confere associação à sala, anfitrião no início, turno atual e revisão.
-- O jogo envia o snapshot; o banco projeta dinheiro/jogadores/propriedades/movimentações
-- em tabelas pesquisáveis para que esses dados não fiquem somente dentro de um JSON.
create or replace function public.save_game_snapshot(
  p_room_id uuid,
  p_state jsonb,
  p_expected_revision bigint
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_room public.rooms%rowtype;
  v_new_revision bigint;
  v_player jsonb;
  v_player_key text;
  v_user_id uuid;
  v_seat integer;
  v_owner integer;
  v_square integer;
  v_level integer;
  v_tx jsonb;
  v_tx_index integer := 0;
  v_current_user text;
  v_winner text;
  v_participants jsonb := '[]'::jsonb;
  v_owned jsonb;
  v_assets jsonb;
  v_player_count integer;
begin
  if (select auth.uid()) is null then raise exception 'Sessão inválida.'; end if;
  if jsonb_typeof(p_state -> 'P') is distinct from 'array' or jsonb_typeof(p_state -> 'own') is distinct from 'array' or jsonb_typeof(p_state -> 'lvl') is distinct from 'array' then
    raise exception 'Snapshot de partida inválido.';
  end if;

  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'Sala não encontrada.'; end if;
  if not exists (select 1 from public.room_members where room_id = p_room_id and user_id = (select auth.uid())) then
    raise exception 'Você não participa desta sala.';
  end if;
  if v_room.revision <> p_expected_revision then
    raise exception 'A partida foi atualizada por outro jogador. Sincronize a tela antes de tentar novamente.';
  end if;

  if v_room.status = 'lobby' then
    if v_room.host_id <> (select auth.uid()) then raise exception 'Somente o anfitrião pode iniciar a partida.'; end if;
    select count(*) into v_player_count from public.room_members where room_id = p_room_id;
    if v_player_count < 2 then raise exception 'São necessários pelo menos 2 jogadores.'; end if;
  elsif v_room.status = 'playing' then
    v_current_user := v_room.state -> 'P' -> ((v_room.state ->> 'cur')::integer) ->> 'u';
    if v_current_user is distinct from (select auth.uid())::text then
      raise exception 'Aguarde sua vez. Só o jogador da vez pode salvar uma jogada.';
    end if;
  else
    raise exception 'Esta partida já foi encerrada.';
  end if;

  v_winner := nullif(p_state ->> 'win', '');
  v_new_revision := v_room.revision + 1;

  -- Se houver vencedor, arquiva um resumo e limpa todos os dados ativos da partida.
  if v_winner is not null then
    for v_player, v_seat in
      select value, (ordinality - 1)::integer
      from jsonb_array_elements(p_state -> 'P') with ordinality
    loop
      select coalesce(jsonb_agg((ordinality - 1)::integer order by ordinality), '[]'::jsonb),
             coalesce(jsonb_agg(jsonb_build_object(
               'square_index', (ordinality - 1)::integer,
               'building_level', coalesce((p_state -> 'lvl' ->> ((ordinality - 1)::integer))::integer, 0)
             ) order by ordinality), '[]'::jsonb)
      into v_owned, v_assets
      from jsonb_array_elements_text(p_state -> 'own') with ordinality
      where value::integer = v_seat;

      v_participants := v_participants || jsonb_build_array(jsonb_build_object(
        'name', v_player ->> 'n',
        'money_at_end', coalesce((v_player ->> 'm')::bigint, 0),
        'bankrupt', coalesce((v_player ->> 'out')::integer, 0) = 1,
        'position', coalesce((v_player ->> 'pos')::integer, 0),
        'property_squares', v_owned,
        'property_assets', v_assets
      ));
    end loop;

    insert into public.match_history(room_id, room_code, winner_name, participants, finished_at)
    values (p_room_id, v_room.room_code, v_winner, v_participants, now())
    on conflict (room_id) do update set winner_name=excluded.winner_name, participants=excluded.participants, finished_at=excluded.finished_at;

    delete from public.room_transactions where room_id = p_room_id;
    delete from public.room_properties where room_id = p_room_id;
    delete from public.match_players where room_id = p_room_id;

    update public.rooms
      set status='finished', winner_name=v_winner,
          state=jsonb_build_object('finished', true, 'win', v_winner),
          revision=v_new_revision, updated_at=now(), finished_at=now()
      where id=p_room_id;
    return v_new_revision;
  end if;

  -- Atualiza snapshot de partida.
  update public.rooms
    set status='playing', state=p_state, revision=v_new_revision, updated_at=now()
    where id=p_room_id;

  -- Recria a projeção dos participantes com os saldos/posições mais recentes.
  delete from public.match_players where room_id = p_room_id;
  for v_player, v_seat in
    select value, (ordinality - 1)::integer
    from jsonb_array_elements(p_state -> 'P') with ordinality
  loop
    v_player_key := coalesce(v_player ->> 'u', 'seat-' || v_seat::text);
    v_user_id := null;
    if v_player_key ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      v_user_id := v_player_key::uuid;
    end if;
    insert into public.match_players(
      room_id, player_key, user_id, display_name, seat, is_bot, money,
      board_position, jail_turns, skip_turns, habeas_cards, free_buy_cards, is_bankrupt
    ) values (
      p_room_id, v_player_key, v_user_id, left(coalesce(v_player ->> 'n','Jogador'),40), v_seat,
      coalesce((v_player ->> 'b')::integer,0)=1,
      greatest(coalesce((v_player ->> 'm')::bigint,0),0),
      greatest(least(coalesce((v_player ->> 'pos')::integer,0),39),0),
      greatest(coalesce((v_player ->> 'jail')::integer,0),0),
      greatest(coalesce((v_player ->> 'sk')::integer,0),0),
      greatest(coalesce((v_player ->> 'hc')::integer,0),0),
      greatest(coalesce((v_player ->> 'cl')::integer,0),0),
      coalesce((v_player ->> 'out')::integer,0)=1
    );
  end loop;

  -- Reconstrói o mapa de propriedades: 0-3 casas e 4 = hotel (substitui as 4 casas).
  delete from public.room_properties where room_id = p_room_id;
  for v_square in 0..least(jsonb_array_length(p_state -> 'own') - 1, 39) loop
    v_owner := coalesce((p_state -> 'own' ->> v_square)::integer, -1);
    if v_owner >= 0 and v_owner < jsonb_array_length(p_state -> 'P') then
      v_player_key := p_state -> 'P' -> v_owner ->> 'u';
      v_level := coalesce((p_state -> 'lvl' ->> v_square)::integer, 0);
      insert into public.room_properties(room_id, square_index, owner_player_key, building_level)
      values (p_room_id, v_square, v_player_key, greatest(least(v_level,4),0));
    end if;
  end loop;

  -- Guarda as últimas 40 movimentações financeiras, com valores positivos e negativos.
  delete from public.room_transactions where room_id = p_room_id;
  if jsonb_typeof(p_state -> 'ledger') = 'array' then
    for v_tx in select value from jsonb_array_elements(p_state -> 'ledger') limit 40 loop
      v_player_key := coalesce(v_tx ->> 'playerKey', '');
      if exists (select 1 from public.match_players where room_id=p_room_id and player_key=v_player_key) then
        insert into public.room_transactions(room_id, entry_index, player_key, player_name, amount, description)
        values (p_room_id, v_tx_index, v_player_key, left(coalesce(v_tx ->> 'player','Jogador'),40), coalesce((v_tx ->> 'amount')::bigint,0), left(coalesce(v_tx ->> 'desc','Movimentação'),120));
        v_tx_index := v_tx_index + 1;
      end if;
    end loop;
  end if;

  return v_new_revision;
end;
$$;

-- 8) Ativar Row Level Security em todas as tabelas expostas.
alter table public.profiles enable row level security;
alter table public.rooms enable row level security;
alter table public.room_members enable row level security;
alter table public.match_players enable row level security;
alter table public.room_properties enable row level security;
alter table public.room_transactions enable row level security;
alter table public.match_history enable row level security;

-- Permissões mínimas: o navegador consulta; escritas críticas passam pelas RPCs acima.
revoke all on table public.profiles, public.rooms, public.room_members,
  public.match_players, public.room_properties, public.room_transactions,
  public.match_history from anon, authenticated;
grant select, update on table public.profiles to authenticated;
grant select on table public.rooms, public.room_members, public.match_players,
  public.room_properties, public.room_transactions, public.match_history to authenticated;

-- Políticas de perfil.
drop policy if exists "profile_read_own" on public.profiles;
create policy "profile_read_own" on public.profiles
for select to authenticated using (id = (select auth.uid()));
drop policy if exists "profile_update_own" on public.profiles;
create policy "profile_update_own" on public.profiles
for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Políticas de sala e seus dados: somente pessoas que pertencem à sala conseguem ler.
drop policy if exists "room_members_read_room" on public.rooms;
create policy "room_members_read_room" on public.rooms
for select to authenticated using (private.is_room_member(id));
drop policy if exists "room_members_read_members" on public.room_members;
create policy "room_members_read_members" on public.room_members
for select to authenticated using (private.is_room_member(room_id));
drop policy if exists "room_members_read_players" on public.match_players;
create policy "room_members_read_players" on public.match_players
for select to authenticated using (private.is_room_member(room_id));
drop policy if exists "room_members_read_properties" on public.room_properties;
create policy "room_members_read_properties" on public.room_properties
for select to authenticated using (private.is_room_member(room_id));
drop policy if exists "room_members_read_transactions" on public.room_transactions;
create policy "room_members_read_transactions" on public.room_transactions
for select to authenticated using (private.is_room_member(room_id));
drop policy if exists "room_members_read_history" on public.match_history;
create policy "room_members_read_history" on public.match_history
for select to authenticated using (private.is_room_member(room_id));

-- Escritas públicas/anônimas são bloqueadas; somente as RPCs autenticadas podem gravar.
revoke all on function public.create_room(text) from public, anon;
revoke all on function public.join_room(text, text) from public, anon;
revoke all on function public.save_game_snapshot(uuid, jsonb, bigint) from public, anon;
grant execute on function public.create_room(text) to authenticated;
grant execute on function public.join_room(text, text) to authenticated;
grant execute on function public.save_game_snapshot(uuid, jsonb, bigint) to authenticated;

-- Ativar Realtime para as duas tabelas que o site acompanha em tempo real.
do $$
declare
  v_table text;
begin
  foreach v_table in array array['rooms', 'room_members'] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = v_table
    ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
end;
$$;

-- Pronto: o site pode usar Auth, RPC e Realtime com a chave pública.
