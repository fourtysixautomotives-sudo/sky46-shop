-- SKY46 shop: database schema for Supabase (run once in the SQL editor)

create table if not exists admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz default now()
);

create or replace function is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid());
$$;

create table if not exists categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text unique not null,
  position int default 0,
  created_at timestamptz default now()
);

create table if not exists products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text unique not null,
  sku text unique,
  brand text,
  description text,
  category_id uuid references categories(id) on delete set null,
  price numeric(10,2) not null default 0,          -- selling price incl. VAT, EUR
  compare_at_price numeric(10,2),                   -- old price shown crossed out
  cost numeric(10,2),                               -- what you pay the supplier
  stock int not null default 0,
  low_stock_at int not null default 3,
  weight_g int,
  images text[] default '{}',
  active boolean not null default true,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

create table if not exists customers (
  id uuid primary key default gen_random_uuid(),
  name text,
  email text unique,
  phone text,
  address text,
  city text,
  postcode text,
  country text default 'Cyprus',
  notes text,
  created_at timestamptz default now()
);

create table if not exists discounts (
  id uuid primary key default gen_random_uuid(),
  code text unique not null,
  type text not null check (type in ('percent','fixed','free_shipping')),
  value numeric(10,2) not null default 0,
  min_order numeric(10,2) default 0,
  max_uses int,
  used int not null default 0,
  starts_at date,
  ends_at date,
  active boolean not null default true,
  created_at timestamptz default now()
);

create table if not exists orders (
  id uuid primary key default gen_random_uuid(),
  number serial unique,
  customer_id uuid references customers(id) on delete set null,
  customer_name text,
  customer_email text,
  customer_phone text,
  shipping_address text,
  delivery text default 'shipping' check (delivery in ('shipping','pickup')),
  status text not null default 'new'
    check (status in ('new','paid','packed','shipped','delivered','cancelled','refunded')),
  payment_status text not null default 'unpaid'
    check (payment_status in ('unpaid','paid','refunded')),
  subtotal numeric(10,2) not null default 0,
  discount_code text,
  discount_total numeric(10,2) not null default 0,
  shipping_total numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  tracking_number text,
  notes text,
  stripe_session_id text,
  created_at timestamptz default now()
);

create table if not exists order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid references orders(id) on delete cascade,
  product_id uuid references products(id) on delete set null,
  name text not null,
  sku text,
  price numeric(10,2) not null,
  qty int not null default 1
);

create table if not exists settings (
  id int primary key default 1 check (id = 1),
  shop_name text default 'SKY46 Detail Center',
  email text,
  phone text default '+357 96 857595',
  address text default 'Mykonou 34, Tseri 2480, Nicosia, Cyprus',
  currency text default 'EUR',
  vat_rate numeric(5,2) default 19,
  shipping_flat numeric(10,2) default 4.00,
  free_shipping_over numeric(10,2) default 60.00,
  pickup_enabled boolean default true,
  low_stock_email boolean default true
);
insert into settings (id) values (1) on conflict do nothing;

-- Row level security: the public can read active products and categories; only admins can change anything.
alter table admins enable row level security;
alter table categories enable row level security;
alter table products enable row level security;
alter table customers enable row level security;
alter table discounts enable row level security;
alter table orders enable row level security;
alter table order_items enable row level security;
alter table settings enable row level security;

create policy "admins see admins" on admins for select using (is_admin());
create policy "public read categories" on categories for select using (true);
create policy "admin write categories" on categories for all using (is_admin()) with check (is_admin());
create policy "public read active products" on products for select using (active or is_admin());
create policy "admin write products" on products for all using (is_admin()) with check (is_admin());
create policy "public read settings" on settings for select using (true);
create policy "admin write settings" on settings for all using (is_admin()) with check (is_admin());
create policy "admin customers" on customers for all using (is_admin()) with check (is_admin());
create policy "admin discounts" on discounts for all using (is_admin()) with check (is_admin());
create policy "admin orders" on orders for all using (is_admin()) with check (is_admin());
create policy "admin order items" on order_items for all using (is_admin()) with check (is_admin());

-- Product photos
insert into storage.buckets (id, name, public) values ('product-images','product-images', true)
  on conflict do nothing;
create policy "public read product images" on storage.objects for select using (bucket_id = 'product-images');
create policy "admin upload product images" on storage.objects for insert with check (bucket_id = 'product-images' and is_admin());
create policy "admin delete product images" on storage.objects for delete using (bucket_id = 'product-images' and is_admin());

-- After creating your login in Authentication > Users, make it an admin:
-- insert into admins (user_id) select id from auth.users where email = 'YOUR-EMAIL';
