-- Create profiles rows server-side via a trigger on auth.users, instead of
-- relying on a client-side insert right after sign-up. This fixes an RLS
-- race: when email confirmation is enabled, signUp() succeeds but there's
-- no session yet, so a client insert into public.profiles fails the
-- "auth.uid() = id" check. security definer runs this with elevated
-- privileges, bypassing RLS, so it works regardless of session/confirmation
-- timing.

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    insert into public.profiles (id, username, display_name)
    values (
        new.id,
        coalesce(new.raw_user_meta_data ->> 'username', 'user_' || substr(new.id::text, 1, 8)),
        coalesce(new.raw_user_meta_data ->> 'display_name', 'New player')
    )
    on conflict (id) do nothing;
    return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;

create trigger on_auth_user_created
    after insert on auth.users
    for each row execute function public.handle_new_user();
