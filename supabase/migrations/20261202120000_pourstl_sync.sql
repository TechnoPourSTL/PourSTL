create table public.pourstl_sync_records (
    user_id uuid not null references auth.users (id) on delete cascade,
    collection text collate "C" not null check (collection in ('recipes', 'favorites', 'inventory', 'shopping')),
    record_id text collate "C" not null check (octet_length(record_id) <= 512 and record_id ~ '^[A-Za-z0-9_-]+$'),
    payload jsonb check (
        payload is null or (jsonb_typeof(payload) = 'object' and octet_length(payload::text) <= 524288)
    ),
    revision bigint not null check (revision >= 1),
    updated_at timestamptz not null default now(),
    primary key (user_id, collection, record_id)
);

alter table public.pourstl_sync_records enable row level security;

revoke all on public.pourstl_sync_records from public, anon, authenticated;
grant select on public.pourstl_sync_records to authenticated;

create policy "Account owners can read their sync records"
on public.pourstl_sync_records for select to authenticated
using (
    user_id = (select auth.uid())
    and coalesce((select auth.jwt()) ->> 'is_anonymous', 'false') = 'false'
);

-- Writes are available only through this function. The authenticated session
-- supplies the owner and the revision predicate keeps stale clients from
-- overwriting changes. Null payloads retain a revision for deleted records.
create function public.pourstl_write_sync_record(
    p_collection text,
    p_record_id text,
    p_payload jsonb,
    p_expected_revision bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    caller_id uuid := auth.uid();
    saved public.pourstl_sync_records%rowtype;
    content jsonb := nullif(p_payload, 'null'::jsonb);
begin
    if caller_id is null or (auth.jwt() ->> 'is_anonymous') = 'true' then
        raise sqlstate 'PT401' using message = 'Sign-in required';
    end if;

    if p_collection is null or p_collection not in ('recipes', 'favorites', 'inventory', 'shopping')
        or p_record_id is null or octet_length(p_record_id) > 512 or p_record_id collate "C" !~ '^[A-Za-z0-9_-]+$'
        or p_expected_revision is null or p_expected_revision < 0
        or (content is not null and (jsonb_typeof(content) != 'object' or octet_length(content::text) > 524288)) then
        raise sqlstate 'PT400' using message = 'Invalid sync record';
    end if;

    if p_expected_revision = 0 then
        insert into public.pourstl_sync_records (user_id, collection, record_id, payload, revision)
        values (caller_id, p_collection, p_record_id, content, 1)
        on conflict (user_id, collection, record_id) do nothing
        returning * into saved;
    else
        update public.pourstl_sync_records
        set payload = content, revision = revision + 1, updated_at = now()
        where user_id = caller_id
          and collection = p_collection
          and record_id = p_record_id
          and revision = p_expected_revision
        returning * into saved;
    end if;

    if not found then
        raise sqlstate 'PT409' using message = 'Sync record revision changed';
    end if;

    return to_jsonb(saved);
end;
$$;

revoke all on function public.pourstl_write_sync_record(text, text, jsonb, bigint) from public, anon, authenticated;
grant execute on function public.pourstl_write_sync_record(text, text, jsonb, bigint) to authenticated;
