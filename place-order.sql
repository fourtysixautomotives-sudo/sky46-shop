-- Lets shop visitors place an order. Prices, stock, discounts and shipping are all checked here on the server,
-- so nothing the browser sends can change what a product costs.
create or replace function place_order(p_customer jsonb, p_items jsonb, p_delivery text, p_discount text default null)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  s settings%rowtype;
  it jsonb;
  p products%rowtype;
  q int;
  v_sub numeric := 0;
  v_disc numeric := 0;
  v_ship numeric := 0;
  v_free boolean := false;
  d discounts%rowtype;
  c_id uuid;
  o orders%rowtype;
  v_email text := lower(trim(p_customer->>'email'));
  v_name text := trim(p_customer->>'name');
begin
  if coalesce(v_name,'') = '' or coalesce(v_email,'') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Please enter your name and a valid email.';
  end if;
  if p_delivery not in ('shipping','pickup') then raise exception 'Choose shipping or pickup.'; end if;
  if jsonb_array_length(coalesce(p_items,'[]')) = 0 then raise exception 'Your cart is empty.'; end if;
  select * into s from settings where id = 1;

  for it in select * from jsonb_array_elements(p_items) loop
    q := greatest(1, least(50, (it->>'qty')::int));
    select * into p from products where id = (it->>'id')::uuid and active for update;
    if not found then raise exception 'A product in your cart is no longer available.'; end if;
    if p.stock < q then raise exception '% has only % left.', p.name, greatest(p.stock,0); end if;
    v_sub := v_sub + p.price * q;
  end loop;

  if coalesce(trim(p_discount),'') <> '' then
    select * into d from discounts where upper(code) = upper(trim(p_discount)) and active
      and (starts_at is null or starts_at <= current_date) and (ends_at is null or ends_at >= current_date)
      and (max_uses is null or used < max_uses) and v_sub >= coalesce(min_order,0);
    if found then
      if d.type = 'percent' then v_disc := round(v_sub * d.value / 100, 2);
      elsif d.type = 'fixed' then v_disc := least(v_sub, d.value);
      else v_free := true; end if;
      update discounts set used = used + 1 where id = d.id;
    else
      raise exception 'That discount code is not valid.';
    end if;
  end if;

  if p_delivery = 'shipping' and not v_free and (v_sub - v_disc) < coalesce(s.free_shipping_over, 1e9) then
    v_ship := coalesce(s.shipping_flat, 0);
  end if;
  if p_delivery = 'pickup' and not coalesce(s.pickup_enabled, true) then raise exception 'Pickup is not available.'; end if;

  insert into customers (name, email, phone, address, city, postcode, country)
  values (v_name, v_email, p_customer->>'phone', p_customer->>'address', p_customer->>'city', p_customer->>'postcode', 'Cyprus')
  on conflict (email) do update set name = excluded.name, phone = coalesce(excluded.phone, customers.phone),
    address = coalesce(nullif(excluded.address,''), customers.address), city = coalesce(nullif(excluded.city,''), customers.city),
    postcode = coalesce(nullif(excluded.postcode,''), customers.postcode)
  returning id into c_id;

  insert into orders (customer_id, customer_name, customer_email, customer_phone, shipping_address, delivery, status, payment_status,
                      subtotal, discount_code, discount_total, shipping_total, total, notes)
  values (c_id, v_name, v_email, p_customer->>'phone',
          concat_ws(', ', nullif(p_customer->>'address',''), nullif(p_customer->>'postcode',''), nullif(p_customer->>'city','')),
          p_delivery, 'new', 'unpaid', v_sub, case when v_disc > 0 or v_free then upper(trim(p_discount)) end, v_disc, v_ship,
          v_sub - v_disc + v_ship, nullif(p_customer->>'notes',''))
  returning * into o;

  for it in select * from jsonb_array_elements(p_items) loop
    q := greatest(1, least(50, (it->>'qty')::int));
    select * into p from products where id = (it->>'id')::uuid;
    insert into order_items (order_id, product_id, name, sku, price, qty) values (o.id, p.id, p.name, p.sku, p.price, q);
    update products set stock = stock - q, updated_at = now() where id = p.id;
  end loop;

  return jsonb_build_object('number', o.number, 'total', o.total, 'shipping', o.shipping_total, 'discount', o.discount_total);
end;
$$;

revoke all on function place_order(jsonb, jsonb, text, text) from public;
grant execute on function place_order(jsonb, jsonb, text, text) to anon, authenticated;
