-- Core identity tables: profiles (one row per auth.users user) and friendships.

create table public.profiles (
    id uuid primary key references auth.users(id) on delete cascade,
    username text not null unique,
    display_name text not null,
    avatar_url text,
    handicap_index numeric(4,1),
    home_course_id uuid, -- FK added in 0002_courses.sql after courses exists
    created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

create policy "Profiles are viewable by any authenticated user"
    on public.profiles for select
    to authenticated
    using (true);

create policy "Users can insert their own profile"
    on public.profiles for insert
    to authenticated
    with check (auth.uid() = id);

create policy "Users can update their own profile"
    on public.profiles for update
    to authenticated
    using (auth.uid() = id);


create type friendship_status as enum ('pending', 'accepted', 'declined', 'blocked');

create table public.friendships (
    id uuid primary key default gen_random_uuid(),
    requester_id uuid not null references public.profiles(id) on delete cascade,
    addressee_id uuid not null references public.profiles(id) on delete cascade,
    status friendship_status not null default 'pending',
    created_at timestamptz not null default now(),
    constraint no_self_friendship check (requester_id <> addressee_id),
    constraint unique_pair unique (requester_id, addressee_id)
);

alter table public.friendships enable row level security;

create policy "Users can view friendships involving them"
    on public.friendships for select
    to authenticated
    using (auth.uid() = requester_id or auth.uid() = addressee_id);

create policy "Users can create friend requests from themselves"
    on public.friendships for insert
    to authenticated
    with check (auth.uid() = requester_id);

create policy "Either party can update a friendship's status"
    on public.friendships for update
    to authenticated
    using (auth.uid() = requester_id or auth.uid() = addressee_id);

create index friendships_requester_idx on public.friendships(requester_id);
create index friendships_addressee_idx on public.friendships(addressee_id);
