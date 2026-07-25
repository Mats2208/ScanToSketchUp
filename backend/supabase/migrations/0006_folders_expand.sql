-- 0006 — expande folders: orden manual (position fraccionaria, numeric) y
-- sub-carpetas (parent_id, ciclo prevenido en app, no en SQL). scanCount NO
-- es columna: se deriva por COUNT en tiempo de consulta (ver index.ts /
-- server.rb). Nunca se edita 0005 (ya aplicada) — todo lo nuevo va acá.

alter table public.folders add column if not exists position numeric not null default 1;
alter table public.folders add column if not exists parent_id uuid references public.folders (id) on delete set null;

create index if not exists folders_owner_position_idx on public.folders (owner_id, position);
create index if not exists folders_parent_id_idx on public.folders (parent_id);

-- Backfill: las carpetas creadas antes de esta migración (todas en el
-- default 1) reciben una position distinta, en el orden que ya tenían por
-- name (comportamiento previo), para que no queden todas empatadas.
with ranked as (
  select id, row_number() over (partition by owner_id order by name) as rn
  from public.folders
)
update public.folders f set position = ranked.rn
from ranked where f.id = ranked.id;
