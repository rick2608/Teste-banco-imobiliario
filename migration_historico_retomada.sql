-- Banco Imobiliário Online
-- Migração incremental: histórico individual por conta + retomada de partidas em andamento.
-- Execute UMA vez no Supabase > SQL Editor > New query.
-- Não apaga salas em andamento nem altera as credenciais do projeto.

-- 1) Histórico individual: uma linha por jogador e partida concluída.
create table if not exists public.player_match_history (
  room_id uuid not null references public.match_history(room_id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  room_code text not null,
  display_name text not null,
  winner_name text not null,
  money_at_end bigint not null default 0,
  did_win boolean not null default false,
  bankrupt boolean not null default false,
  final_position smallint not null default 0,
  property_squares jsonb not null default '[]'::jsonb,
  property_assets jsonb not null default '[]'::jsonb,
  finished_at timestamptz not null default now(),
  primary key (room_id, user_id)
);

create index if not exists player_match_history_user_finished_idx
  on public.player_match_history(user_id, finished_at desc);

alter table public.player_match_history enable row level security;
revoke all on table public.player_match_history from anon, authenticated;
grant select on table public.player_match_history to authenticated;

drop policy if exists "player_reads_own_match_history" on public.player_match_history;
create policy "player_reads_own_match_history"
  on public.player_match_history
  for select to authenticated
  using (user_id = (select auth.uid()));

-- 2) Quando uma partida termina e match_history é gravado, arquiva o resumo
-- para cada participante usando o ID permanente da conta (não o e-mail como chave).
create or replace function private.archive_player_match_history()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member record;
  v_participant jsonb;
  v_did_win boolean;
  v_winner_assigned boolean := false;
begin
  for v_member in
    select rm.user_id, rm.display_name, rm.seat
    from public.room_members rm
    where rm.room_id = new.room_id
    order by rm.seat
  loop
    v_participant := coalesce(new.participants -> v_member.seat, '{}'::jsonb);
    v_did_win := coalesce(v_participant ->> 'name', v_member.display_name) = new.winner_name
                 and not coalesce((v_participant ->> 'bankrupt')::boolean, false)
                 and not v_winner_assigned;
    if v_did_win then
      v_winner_assigned := true;
    end if;

    insert into public.player_match_history (
      room_id, user_id, room_code, display_name, winner_name,
      money_at_end, did_win, bankrupt, final_position,
      property_squares, property_assets, finished_at
    ) values (
      new.room_id,
      v_member.user_id,
      new.room_code,
      left(coalesce(v_participant ->> 'name', v_member.display_name), 40),
      new.winner_name,
      coalesce(nullif(v_participant ->> 'money_at_end', '')::bigint, 0),
      v_did_win,
      coalesce((v_participant ->> 'bankrupt')::boolean, false),
      greatest(0, least(coalesce((v_participant ->> 'position')::integer, 0), 39)),
      coalesce(v_participant -> 'property_squares', '[]'::jsonb),
      coalesce(v_participant -> 'property_assets', '[]'::jsonb),
      new.finished_at
    )
    on conflict (room_id, user_id) do update set
      room_code = excluded.room_code,
      display_name = excluded.display_name,
      winner_name = excluded.winner_name,
      money_at_end = excluded.money_at_end,
      did_win = excluded.did_win,
      bankrupt = excluded.bankrupt,
      final_position = excluded.final_position,
      property_squares = excluded.property_squares,
      property_assets = excluded.property_assets,
      finished_at = excluded.finished_at;
  end loop;
  return new;
end;
$$;

revoke all on function private.archive_player_match_history() from public, anon, authenticated;
drop trigger if exists archive_player_match_history_after_finish on public.match_history;
create trigger archive_player_match_history_after_finish
  after insert or update on public.match_history
  for each row execute function private.archive_player_match_history();

-- 3) Backfill: inclui no histórico individual partidas que já estavam
-- arquivadas antes desta migração, quando seus participantes ainda existem.
insert into public.player_match_history (
  room_id, user_id, room_code, display_name, winner_name,
  money_at_end, did_win, bankrupt, final_position,
  property_squares, property_assets, finished_at
)
select
  h.room_id,
  rm.user_id,
  h.room_code,
  left(coalesce(h.participants -> rm.seat ->> 'name', rm.display_name), 40),
  h.winner_name,
  coalesce(nullif(h.participants -> rm.seat ->> 'money_at_end', '')::bigint, 0),
  coalesce(h.participants -> rm.seat ->> 'name', rm.display_name) = h.winner_name
    and not coalesce((h.participants -> rm.seat ->> 'bankrupt')::boolean, false),
  coalesce((h.participants -> rm.seat ->> 'bankrupt')::boolean, false),
  greatest(0, least(coalesce((h.participants -> rm.seat ->> 'position')::integer, 0), 39)),
  coalesce(h.participants -> rm.seat -> 'property_squares', '[]'::jsonb),
  coalesce(h.participants -> rm.seat -> 'property_assets', '[]'::jsonb),
  h.finished_at
from public.match_history h
join public.room_members rm on rm.room_id = h.room_id
on conflict (room_id, user_id) do nothing;

-- 4) Lista as partidas em andamento pertencentes à conta autenticada.
-- A função permite ao site retomar a sala depois de atualizar/reabrir a página.
create or replace function public.get_my_active_rooms()
returns table (
  room_id uuid,
  room_code text,
  status text,
  revision bigint,
  updated_at timestamptz,
  display_name text,
  player_count bigint
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    r.id,
    r.room_code,
    r.status,
    r.revision,
    r.updated_at,
    rm.display_name,
    (select count(*)::bigint from public.room_members members where members.room_id = r.id)
  from public.rooms r
  join public.room_members rm on rm.room_id = r.id
  where rm.user_id = (select auth.uid())
    and r.status in ('lobby', 'playing')
  order by r.updated_at desc;
$$;

revoke all on function public.get_my_active_rooms() from public, anon;
grant execute on function public.get_my_active_rooms() to authenticated;

-- Pronto. O estado de partidas em andamento continua na tabela rooms.state;
-- partidas concluídas aparecem em player_match_history por conta autenticada.
