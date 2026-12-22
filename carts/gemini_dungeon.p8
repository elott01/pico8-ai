pico-8 cartridge // http://www.pico-8.com
version 43
__lua__
-- the dungeon: combat rooms, deeper each time the left door opens. gemini.p8
-- loads this at its left door, and it starts a run as it arrives. walking
-- home or dying loads gemini.p8 back. run it from carts/, as gemini.p8 says
function _init()
	init_shared()

	-- btnp never repeats here, so a held ❎ swings once, not every 4 frames.
	-- load() puts it back for the hub, whose menus scroll on a held key
	poke(0x5f5c, 255)

	-- ex,ey: arrival. home right, deeper left; lock: shut until spent. both
	-- lock, so once in he prunes the room or dies, and each one cleared is the
	-- choice: home with the purse, or deeper with it at risk
	room = {mx = 0, my = 0, ex = 112, ey = 64,
		doors = {{tx = 15, ty = 8, lock = true, act = go_home}, {tx = 0, ty = 8, lock = true, act = descend}}}

	-- a token is a drop (kind 32) that shines: a 6px coin in the middle of its
	-- 8x8, picked up by the whole tile
	token_frames = 10	-- sprites 33..42
	token_hold = 2		-- frames per shine frame
	token_pause = 70	-- frames between glints
	token_t = 0

	drops = {}

	-- counts swings, so each one hurts a dead weight once (see hurt_zombie)
	swing_n = 0

	-- frames left of a push from a hit (see throw_back)
	push_t = 0

	-- frames ❎ has been held since the press that swung, or 0 (see the ❎ block)
	charge = 0

	-- frames since 🅾️'s dodge began, or 0 (see dodge), and the copies it left
	dash_t, trail = 0, {}

	find_layouts()

	arrive()
	start_run()

	-- the dungeon's track: patterns 0-11, from sfx 16 up, on channels 0-2 as
	-- in gemini.p8. descending loads nothing, so it plays on room to room
	music(0, 500, 7)
end

function _update()
	frame += 1
	if banner_t > 0 then banner_t -= 1 end
	if flash_t > 0 then flash_t -= 1 end
	if ring_t > 0 then ring_t -= 1 end

	-- pruned ones finish dissolving even if he's died meanwhile, and their
	-- batch's count rising
	for z in all(dying) do
		z.t += 1
		if z.t >= 2 + dissolve_frames then del(dying, z) end
	end
	for p in all(pops) do
		p.t += 1
		if p.t >= pop_frames then del(pops, p) end
	end
	if batch_t > 0 then batch_t -= 1 end

	if not alive then
		-- the wait ends only with 🅾️ up, so a press made while dying never
		-- rolls back. btnp doesn't repeat here either (_init)
		if dead_t > 0 then
			frame = 0	-- the prompt's blink starts lit as the wait ends
			if dead_t > 1 or not btn(🅾️) then dead_t -= 1 end
		elseif btnp(🅾️) then
			respawn()
		end
		return
	end

	-- the dodge's clock: it moves him for #dash_steps frames, and he's
	-- untouchable for dash_grace more. its copies fade meanwhile
	if dash_t > 0 then dash_t = (dash_t + 1) % (#dash_steps + dash_grace + 1) end
	for g in all(trail) do
		g.t += 1
		if g.t > #dash_fade then del(trail, g) end
	end
	-- 🅾️ dodges, for 1 stamina: not while he's thrown back, nor until the last
	-- dodge is over
	if btnp(🅾️) and push_t == 0 and dash_t == 0 and enough(1) then
		stamina -= 1
		dodge()
	end
	local dashing = dash_t > 0 and dash_t <= #dash_steps

	-- thrown back by a hit, he can't walk until he lands, nor while he dashes.
	-- nor while he swings: he stands to swing, as zelda's link does, so mashing
	-- roots him. charging, once the press's swing is over, he walks, still
	-- facing where he swung
	if push_t > 0 then
		push_t -= 1
		shove(push_x, push_y, kb_speed)
	elseif dashing then
		-- a copy of him left every other step, where he was
		if dash_t % 2 == 1 then
			add(trail, {x = x, y = y, t = 1, b = bodies[facing], fx = facing == "side" and flipx})
		end
		shove(dash_x, dash_y, dash_steps[dash_t])
	elseif attack == 0 or charge > 5 then
		local f, fx = facing, flipx
		move_player()
		if charge > 0 then facing, flipx = f, fx end
	end

	local d = door_at(x + 4, y + 4)
	if d then d.act(d) end

	-- ❎ swings at once. a swing plays out: a press while the blade is out does
	-- nothing, so the next can't land until the last one's push is over. his
	-- feet stand too. held on, it charges the equipped skill (draw_charge); with
	-- none, a hold is only this swing, or the blade would stay out for nothing.
	-- not mid-dash
	if btnp(❎) and attack == 0 and not dashing then
		swing()
		swing_n += 1
		thrown, walk_t, charge = false, 0, skill > 0 and 1 or 0
		hit_crate(attack_tier + 1, sword_box())
	elseif charge > 0 then
		if btn(❎) then
			-- the blade stays out. past the swing's 6 frames it hurts nothing,
			-- and if stamina won't cover the skill, its bar says so then
			charge += 1
			attack = max(attack, 2)
			if charge == charge_frames and can_fire() then sound(42) end
			if charge == 6 then
				thrown = true
				if skill > 0 then enough(skill_costs[skill]) end
			end
		else
			-- let go of a full charge: the skill fires out of a swing, for show,
			-- as zero-shot's always did, and costs its stamina, every time,
			-- whether or not there's anything for it to do (owner, 2026-11-28)
			if charge >= charge_frames and can_fire() then
				skill_fx[skill_names[skill]]()
				sound(47 + skill)
				stamina -= skill_costs[skill]
				attack, thrown = 6, true
			end
			charge = 0
		end
	end

	tick_player()
	token_t = (token_t + 1) % (token_frames * token_hold + token_pause)

	-- a release's swing is only a look: its skill does the work. the blade is
	-- out for several frames, and hurts each dead weight once a swing
	if attack > 0 and not thrown then
		local sx, sy = sword_box()
		for z in all(zombies) do
			if z.hit_by != swing_n and hit(sx, sy, z.x, z.y) then
				z.hit_by = swing_n
				hurt_zombie(z, attack_tier + 1)
			end
		end
	end
	update_beam()
	update_pull()
	update_ring()
	update_decoy()
	take_drops()

	-- the flash ticks here, not in update_zombies, which stops for plan mode
	for z in all(zombies) do
		if z.flash > 0 then z.flash -= 1 end
		if hurt <= 0 and dash_t == 0 and plan_t == 0 and hit(x, y, z.x, z.y) then
			health -= 1
			hurt = 30
			sound(46)
			-- the killing hit doesn't throw him: he goes where he stands, as a
			-- pruned dead weight does, with no blink or swing left to freeze
			-- (draw_death). they wait at his edge while he blinks (can_go) and
			-- stand still once he's dead, so none is on him
			if health <= 0 then
				alive, dead_t, hurt, attack = false, rollback_delay, 0, 0
				sound(47)
				-- the fight stops for the rollback screen's theme, patterns
				-- 12-14 from sfx 53: one falling phrase, then 13-14 loop
				music(12, 0, 7)
			else
				-- and loses his charge: charging in a crowd is a risk
				throw_back(z)
				charge = 0
			end
		end
	end
	-- once he's dead nothing moves, from the frame it happens: his blink is
	-- cleared, so can_go would let them step onto him
	if not alive then return end

	update_pending()
	update_zombies()
	update_room()
end

function _draw()
	cls()
	draw_hud()
	map(room.mx, room.my, 0, 0, 16, 16)
	-- drops lie on the floor, under everyone. tinted to the bar they fill;
	-- tokens shine instead
	for d in all(drops) do
		local k = d.kind
		if k == 32 then
			local f = token_t \ token_hold
			if f < token_frames then k += 1 + f end
		else
			pal(7, k == 13 and health_col or stamina_col)
		end
		spr(k, d.x, d.y)
		pal()
	end
	for z in all(dying) do
		draw_dying(z)
	end
	if alive then
		if decoy then draw_decoy(decoy) end
		draw_trail()
		draw_player()
		draw_charge()
		for b in all(beams) do draw_beam(b) end
		-- /compact's ring grows out from him, and fades in a dither
		if ring_t > 0 then
			fillp(ring_t < 3 and 0x5a5a or 0)
			circ(x + 3.5, y + 3.5, ring_r(), ring_col)
			fillp()
		end
	end
	for p in all(pending) do
		draw_mark(p)
	end
	for z in all(zombies) do
		draw_zombie(z)
	end
	-- a batch's count, over everything, shadowed so tokens behind can't hide it
	for p in all(pops) do
		local s, py = "x"..p.n, p.y - p.t \ 4
		print(s, p.x + 1, py + 1, 0)
		print(s, p.x, py, 10)
	end

	if alive and banner_t > 0 then centre(banner_msg, 60, 7) end

	if not alive then
		draw_death()
		print("game over", 46, 60, 8)
		if dead_t == 0 and frame % 30 < 20 then centre("press 🅾️ to rollback", 70, 7) end
	end
end

-- home is gemini.p8. it heals, whichever way he got there
function go_home()
	health = health_max
	go("gemini.p8")
end

-- frames the death screen ignores 🅾️, so a press from the fight he died in
-- doesn't roll back
rollback_delay = 15

-- dying drops the purse (tokens). the stash is safe
function respawn()
	rollbacks += 1
	stamina, tokens = stamina_max, 0
	rolled = 1
	go_home()
end

function sword_box()
	local dx, dy = sword_ofs()
	return x + dx, y + dy
end

function hit(ax, ay, bx, by)
	return ax < bx + 8 and ax + 8 > bx and ay < by + 8 and ay + 8 > by
end

function mid_tile(px, py)
	return (px + 4) \ 8, (py + 4) \ 8
end

-- batching: a prune within batch_window frames of the last joins its batch,
-- and the nth of a batch drops n tokens, up to batch_max. the window starts
-- again at each, so a batch runs while he keeps pruning
batch_window = 30
batch_max = 3
pop_frames = 24		-- the "x2" over a batched prune: frames up, 1px every 4

-- every prune goes through here: a swing that takes the last hp, or the beam.
-- it leaves as it was, holes and all, to dissolve, its tokens where it was
function prune(z)
	del(zombies, z)
	pruned += 1
	z.t = 0
	add(dying, z)
	batch = batch_t > 0 and batch + 1 or 1
	batch_t = batch_window
	-- one note of sfx 36, a step higher for each prune in the batch
	sfx(36, 3, min(batch, 8) - 1, 1)
	-- 4px apart, so a batch's 6px coins read as so many coins, not a bar, and
	-- inside the outer walls: one half over a door hid it
	local n = min(batch, batch_max)
	for i = 1, n do
		add(drops, {x = mid(8, z.x + (i - 1) * 4 - (n - 1) * 2, 112), y = z.y, kind = 32})
	end
	-- kept clear of the hud as it rises, and its shadow off the right wall
	if n > 1 then add(pops, {x = min(z.x + 1, 111), y = max(z.y - 6, 14), t = 0, n = n}) end
end

dissolve_frames = 8	-- after two frames white

hit_flash = 4		-- frames white, counting the one it's hit on
kb_frames = 4		-- frames pushed, kb_speed px each: about a tile
kb_speed = 2
hit_daze = 8		-- frames it stands once the push ends

-- n damage, the way a swing hurts a crate. one that's left shows more holes,
-- flashes, and the blade pushes it back. a frozen one isn't pushed: it would go
-- when it thawed. nor is one grep's drops hurt (still): they fly at him, so a
-- push along them would throw it onto him
function hurt_zombie(z, n, still)
	z.hp -= n
	sound(35)
	if z.hp <= 0 then
		prune(z)
		return
	end
	-- one hit from pruned is always the most holes, whatever it started with
	z.holes = hole_n[tier_max + 1 - z.hp]
	z.flash = hit_flash
	if plan_t == 0 and not still then
		local dx, dy = sword_ofs()
		z.kx, z.ky, z.kb = dx / 8, dy / 8, kb_frames
		z.daze = max(z.daze, kb_frames + hit_daze)
	end
end

-- a dead weight that hurts him throws him back a tile, as a swing throws it:
-- away from it along whichever axis it's further off on, or backwards if it's
-- dead on top of him. whole px, so he still fits one-tile gaps. it stands a
-- moment, so it ends up in the blade's reach instead of on top of him
function throw_back(z)
	local dx, dy = x - z.x, y - z.y
	if dx == 0 and dy == 0 then
		dx, dy = sword_ofs()
		dx, dy = -dx, -dy
	end
	if abs(dx) >= abs(dy) then dx, dy = sgn(dx), 0 else dx, dy = 0, sgn(dy) end
	push_x, push_y, push_t = dx, dy, kb_frames
	z.daze = max(z.daze, kb_frames + hit_daze)
end

-- moves him s px along dx,dy, for a push or a dash: one axis at a time, as
-- theirs is. a door stops it too, or a hit by the entrance could throw him
-- home, and a dash by it take him there
function shove(dx, dy, s)
	local nx, ny = x + dx * s, y + dy * s
	if box_free(nx, y) and not is_door(nx + 4, y + 4) then x = nx end
	if box_free(x, ny) and not is_door(x + 4, ny + 4) then y = ny end
end

-- 🅾️'s dodge (2n step 4): two tiles in a fifth of a second, px a frame, in
-- whole px so he fits one-tile gaps, through dead weights. walls, crates and
-- doors stop it, as they stop a push
dash_steps = split"3,3,3,3,2,2"
-- frames he stays untouchable after, to step off a dead weight it ended on: he
-- walks a px a frame, and one is 8 wide
dash_grace = 8
-- its copies' colours by age, grey to dark blue
dash_fade = split"6,6,5,5,1,1,1,1"

-- the way the d-pad points, diagonals too, or with none held the way he
-- faces. it cuts a swing short, and keeps a charge, whose held blade stays out
function dodge()
	dash_x, dash_y = 0, 0
	for p in all(pads) do
		if btn(p[1]) then dash_x += p[2] dash_y += p[3] end
	end
	if dash_x == 0 and dash_y == 0 then
		dash_x, dash_y = sword_ofs()
		dash_x, dash_y = dash_x / 8, dash_y / 8
	end
	dash_t, thrown = 1, true
	if charge == 0 then attack = 0 end
	sound(43)
end

-- afterimages, under him and the dead weights, in one flat colour each
function draw_trail()
	for g in all(trail) do
		flat(dash_fade[g.t])
		draw_rows(g.b, g.x, g.y, g.fx, 0, 7)
		draw_rows(48, g.x, g.y, g.fx, 7, 1)
	end
	pal()
end

-- the tile id is the damage state. a swing adds attack_tier + 1, and a beam
-- breaks it
crate_base, crate_stages = 144, 3

-- n stages to a crate under px,py's centre
function hit_crate(n, px, py)
	local tx, ty = mid_tile(px, py)
	if tx < 0 or tx > 15 or ty < 0 or ty > 15 then return end
	local mx, my = room.mx + tx, room.my + ty
	local st = mget(mx, my) - crate_base
	if st < 0 or st >= crate_stages then return end
	st += n
	if st < crate_stages then
		mset(mx, my, crate_base + st)
		sound(40)
	else
		mset(mx, my, 129)
		sound(41)
		flow_at = nil
		drop_from(tx, ty)
	end
end

-- odds out of 100. kind is the hud sprite: 13 heart, 14 bolt
drop_heart = 20
drop_bolt = 30

function drop_from(tx, ty)
	local r = rnd(100)
	if r < drop_heart + drop_bolt then
		add(drops, {x = tx * 8, y = ty * 8, kind = r < drop_heart and 13 or 14})
	end
end

-- a token always, the rest only when it would help
function take_drops()
	for d in all(drops) do
		-- not on its way past him to a match
		if not d.to and hit(x, y, d.x, d.y) then
			if d.kind == 32 then
				tokens = min(tokens + 1, token_max)
				sound(37)
				del(drops, d)
			elseif d.kind == 13 and health < health_max then
				health += 1
				sound(38)
				del(drops, d)
			elseif d.kind == 14 and stamina < stamina_max then
				stamina = stamina_max
				sound(39)
				stam_t = 0
				del(drops, d)
			end
		end
	end
end

-- a flow index's top-left in px
function tile_xy(i)
	return i % 16 * 8, i \ 16 * 8
end

-- reachable non-door tiles, or a room could never be spent
function floor_tiles()
	local t = {}
	for i = 0, 255 do
		if flow[i] and not is_door(tile_xy(i)) then add(t, i) end
	end
	return t
end

-- zombie bodies 17-19 share the knight's feet row, so his steps fit
function spawn_zombie(zx, zy)
	add(zombies, {x = zx, y = zy, speed = 0.75, daze = 0, hp = zombie_hp(depth), holes = 0,
		flash = 0, kb = 0, hit_by = 0, walk_t = 0, body = 17, side = true, flipx = false, lost = 0})
end

-- pruning zeroes weights, so a hit dead weight shows holes. x,y pairs in the
-- body, in the order they open. hole_n is how many by how close it is to
-- pruned: 1 hit away is the last, and zombie_hp's cap is one more than its size
holes = split"3,1,5,5,5,0,2,3,3,6,2,1,4,2,4,4,1,5,5,3"
hole_n = split"2,5,10"

-- draws everything in colour c, until the next pal()
function flat(c)
	for i = 1, 15 do pal(i, c) end
end

-- blacks out pixel i,j of sprite n drawn at x,y, only if the sprite has one
-- there: a side view has no left hand to lose
function zero(n, x, y, fx, i, j)
	if sget(n % 16 * 8 + i, n \ 16 * 8 + j) > 0 then
		pset(x + (fx and 7 - i or i), y + j, 0)
	end
end

function punch(z, fx)
	for k = 1, z.holes do
		zero(z.body, z.x, z.y, fx, holes[k * 2 - 1], holes[k * 2])
	end
end

function draw_zombie(z)
	local fx = z.side and z.flipx
	-- frozen. blinks before it thaws
	if plan_t > plan_warn or plan_t % 4 > 1 then pal(plan_pal) end
	-- hit, over it
	if z.flash > 0 then flat(7) end
	draw_rows(z.body, z.x, z.y, fx, 0, 7)
	draw_rows(step_spr(z.side and walk_cycle or walk_cycle_ud, z.walk_t),
		z.x, z.y, fx, 7, 1)
	pal()
	punch(z, fx)
end

-- pruned: white for two frames, then its pixels go out in a scattered order.
-- drawn under everything else, so the black it leaves only lands on floor
function draw_dying(z)
	local fx = z.side and z.flipx
	if z.t < 2 then flat(7) end
	spr(z.body, z.x, z.y, 1, 1, fx)
	pal()
	punch(z, fx)
	for j = 0, 7 do
		for i = 0, 7 do
			if dissolved(i, j, z.t) then zero(z.body, z.x, z.y, fx, i, j) end
		end
	end
end

-- whether pixel i,j is out, t frames into a dissolve: none for the two white
-- frames, then more each frame, in a fixed scattered order
function dissolved(i, j, t)
	return (i * 5 + j * 3) % 8 < (t - 2) / dissolve_frames * 8
end

-- he goes as a pruned dead weight does, in the wait before the rollback
-- prompt, and over everything, so dead weights crowding him can't hide it.
-- he's drawn from several sprites and palettes, so it's done on the screen:
-- what's under his 8x8 is kept, he's drawn there on black, and each pixel is
-- then his, whitened or kept, or what was under him
function draw_death()
	local t = rollback_delay - dead_t
	if t >= 2 + dissolve_frames then return end
	local under = {}
	for j = 0, 7 do
		for i = 0, 7 do
			under[i + j * 8] = pget(x + i, y + j)
		end
	end
	rectfill(x, y, x + 7, y + 7, 0)
	draw_player()
	for j = 0, 7 do
		for i = 0, 7 do
			if pget(x + i, y + j) == 0 or dissolved(i, j, t) then
				pset(x + i, y + j, under[i + j * 8])
			elseif t < 2 then
				pset(x + i, y + j, 7)
			end
		end
	end
end

-- flow field: bfs from your tile, rebuilt when it changes. no corner-cutting
nbrs = {{-1, 0}, {1, 0}, {0, -1}, {0, 1}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}}

function open_tile(tx, ty)
	return tx >= 0 and tx < 16 and ty >= 0 and ty < 16
	and not fget(mget(room.mx + tx, room.my + ty), 0)
end

function can_step(tx, ty, dx, dy)
	return open_tile(tx + dx, ty + dy)
	and (dx == 0 or dy == 0 or (open_tile(tx + dx, ty) and open_tile(tx, ty + dy)))
end

function build_flow(ptx, pty)
	flow = {}
	local q, head = {ptx + pty * 16}, 1
	flow[q[1]] = 0
	while head <= #q do
		local i = q[head]
		head += 1
		local tx, ty = i % 16, i \ 16
		for n in all(nbrs) do
			-- off-edge indexes alias, but can_step checks real coords
			local j = tx + n[1] + (ty + n[2]) * 16
			if not flow[j] and can_step(tx, ty, n[1], n[2]) then
				flow[j] = flow[i] + 1
				add(q, j)
			end
		end
	end
end

function is_solid(px, py)
	return fget(tile_at(px, py), 0)
end

-- surround: near ones each take a side of their own round the target, one of
-- the 8 nbrs, so they come at it from every side and not in a line. nearest
-- first, each the free side closest to it, if it can walk straight there. if
-- not, it walks the field round whatever's in the way and takes one after:
-- heading for a side through a wall slid one along it, away from the way out.
-- retaken every frame, so a pushed one gives its side up and picks again when
-- it stops
spot_tiles = 5		-- how near on foot
spot_ring = 12		-- px out it gathers, before it closes in
spot_lost = 30		-- frames on the field when it makes no headway

-- nothing solid between, walked as they walk: both axes at once, then the one
-- left. 4px a step
function walkable(x0, y0, x1, y1)
	while x0 != x1 or y0 != y1 do
		x0 += mid(-4, x1 - x0, 4)
		y0 += mid(-4, y1 - y0, 4)
		if not box_free(x0, y0) then return false end
	end
	return true
end

function take_spots(ax, ay)
	local near, free = {}, {}
	for s in all(nbrs) do
		if box_free(ax + s[1] * spot_ring, ay + s[2] * spot_ring) then add(free, s) end
	end
	for z in all(zombies) do
		z.spot = nil
		local d = zflow(z)
		if z.kb > 0 or z.lost > 0 or d > spot_tiles then
			z.close = false
		else
			local j = #near + 1
			while j > 1 and zflow(near[j - 1]) > d do
				near[j] = near[j - 1]
				j -= 1
			end
			near[j] = z
		end
	end
	for z in all(near) do
		local b, bd = nil, 999
		for s in all(free) do
			local d = abs(ax + s[1] * spot_ring - z.x) + abs(ay + s[2] * spot_ring - z.y)
			if d < bd then b, bd = s, d end
		end
		if b and walkable(z.x, z.y, ax + b[1] * spot_ring, ay + b[2] * spot_ring) then
			z.spot = b
			del(free, b)
		else
			z.close = false
		end
	end
end

-- gathered on the ring, it closes in on its side: a px into the target's box,
-- so it touches. while he can't be hurt it waits on his edge instead, where
-- the 8 sides make a 3x3 with him and none is in another's way. else, with no
-- side: the next tile downhill, ties toward the target (aim_x, aim_y in px, on
-- tile ptx, pty). adjacent or unreached: at it
function zombie_goal(z, ptx, pty, aim_x, aim_y)
	local s = z.spot
	if s then
		local k = spot_ring
		if z.close then k = hurt + dash_t > 0 and not decoy and 8 or 7 end
		local sx, sy = aim_x + s[1] * k, aim_y + s[2] * k
		if abs(z.x - sx) + abs(z.y - sy) <= 3 then z.close = true end
		return sx, sy
	end
	local tx, ty = mid_tile(z.x, z.y)
	local here = flow[tx + ty * 16]
	if not here or here <= 1 then return aim_x, aim_y end
	local gx, gy, bd, be = aim_x, aim_y, here, 999
	for n in all(nbrs) do
		local nx, ny = tx + n[1], ty + n[2]
		local d = flow[nx + ny * 16]
		if d and d < here and can_step(tx, ty, n[1], n[2]) then
			local e = (nx - ptx) * (nx - ptx) + (ny - pty) * (ny - pty)
			if d < bd or (d == bd and e < be) then
				gx, gy, bd, be = nx * 8, ny * 8, d, e
			end
		end
	end
	return gx, gy
end

-- a step a dead weight may take: not into a wall, and not further into him
-- while he can't be hurt, blinking or dodging. it waits at his edge instead, so
-- the next hit lands as it touches him, as the first does, and one a dodge
-- ended on can't keep him there. one already on him can back out
function can_go(z, nx, ny)
	return box_free(nx, ny) and not ((hurt > 0 or dash_t > 0) and hit(nx, ny, x, y)
		and abs(nx - x) + abs(ny - y) < abs(z.x - x) + abs(z.y - y))
end

-- distance on foot, 999 if unreached
function zflow(z)
	local tx, ty = mid_tile(z.x, z.y)
	return flow[tx + ty * 16] or 999
end

function update_zombies()
	if plan_t > 0 then
		plan_t -= 1
		return
	end

	-- they go for the subagent while it's out, else for him
	local aim_x, aim_y = x, y
	if decoy then aim_x, aim_y = decoy.x, decoy.y end
	local ptx, pty = mid_tile(aim_x, aim_y)
	if flow_at != ptx + pty * 16 then
		flow_at = ptx + pty * 16
		build_flow(ptx, pty)
	end
	take_spots(aim_x, aim_y)

	for i = 1, #zombies do
		local z = zombies[i]
		if z.lost > 0 then z.lost -= 1 end

		-- pushed by a hit, one axis at a time so a wall stops it. clamped too:
		-- box_free can't see past the screen, and doors aren't solid. before
		-- wasx, so its feet don't step while it slides
		if z.kb > 0 then
			z.kb -= 1
			local nx, ny = mid(0, z.x + z.kx * kb_speed, 120), mid(0, z.y + z.ky * kb_speed, 120)
			if box_free(nx, z.y) then z.x = nx end
			if box_free(z.x, ny) then z.y = ny end
		end

		local wasx, wasy = z.x, z.y
		local sp = z.speed

		-- carried by /compact's ring, then dazed: it stands still for both
		if z.daze > 0 then
			z.daze -= 1
			sp = 0
		end

		-- one axis at a time, so walls slide it along
		local gx, gy = zombie_goal(z, ptx, pty, aim_x, aim_y)
		local mx, my = mid(-sp, gx - z.x, sp), mid(-sp, gy - z.y, sp)
		if can_go(z, z.x + mx, z.y) then z.x += mx else mx = 0 end
		if can_go(z, z.x, z.y + my) then z.y += my else my = 0 end

		-- unstack: only the further one yields (both yielding deadlocks at
		-- one-tile gaps). ties go by list order
		local zd = zflow(z)
		for j = 1, #zombies do
			local other = zombies[j]
			if other != z and hit(z.x, z.y, other.x, other.y) then
				local od = zflow(other)
				if zd > od or (zd == od and i > j) then
					local px = z.x < other.x and -sp or sp
					local py = z.y < other.y and -sp or sp
					if can_go(z, z.x + px, z.y) then z.x += px end
					if can_go(z, z.x, z.y + py) then z.y += py end
				end
			end
		end

		-- face the way it moves, or its target when still
		local fx, fy = mx, my
		if fx == 0 and fy == 0 then fx, fy = aim_x - z.x, aim_y - z.y end
		-- 17 side, 18 toward you, 19 walking away
		z.side = abs(fx) > abs(fy)
		if z.side then z.flipx = fx < 0 end
		z.body = z.side and 17 or fy < 0 and 19 or 18

		local d = max(abs(z.x - wasx), abs(z.y - wasy))
		z.walk_t = d > 0 and (z.walk_t + d) % (walk_hold * #walk_cycle) or 0
		-- no headway toward its side, held by a wall or by others in the way:
		-- it walks the field for a while. not while it waits at his edge
		if z.spot and d < .1 and sp > 0 and hurt + dash_t == 0 then z.lost = spot_lost end
	end
end

-- layouts: framed 16x16 map slots with walls inside. duplicates count once
function framed(x0, y0)
	for i = 1, 14 do
		if not (fget(mget(x0 + i, y0 + 1), 0) and fget(mget(x0 + i, y0 + 15), 0)) then
			return false
		end
	end
	for i = 2, 14 do
		for ex in all({x0, x0 + 15}) do
			local t = mget(ex, y0 + i)
			if not (fget(t, 0) or fget(t, 1)) then return false end
		end
	end
	return true
end

-- every slot but the room's own is a layout to copy in
function find_layouts()
	layouts = {}
	local seen = {}
	for sy = 0, 1 do
		for sx = 0, 7 do
			local x0, y0 = sx * 16, sy * 16
			if not (x0 == room.mx and y0 == room.my) and framed(x0, y0) then
				local key, walls = "", 0
				for iy = 2, 14 do
					for ix = 1, 14 do
						local t = mget(x0 + ix, y0 + iy)
						key = key..t..","
						if fget(t, 0) then walls += 1 end
					end
				end
				if walls > 0 and not seen[key] then
					seen[key] = true
					add(layouts, {x = x0, y = y0})
				end
			end
		end
	end
end

-- a random layout, randomly flipped, kept if every door is reachable
function build_layout()
	local ax, ay = room.ex \ 8, room.ey \ 8
	for try = 1, 9 do
		local l = try < 9 and #layouts > 0 and rnd(layouts)
		local fx, fy = rnd() < 0.5, rnd() < 0.5
		for iy = 2, 14 do
			for ix = 1, 14 do
				mset(room.mx + ix, room.my + iy,
					l and mget(l.x + (fx and 15 - ix or ix), l.y + (fy and 16 - iy or iy)) or 129)
			end
		end
		build_flow(ax, ay)
		flow_at = ax + ay * 16
		local ok = open_tile(ax, ay)
		for d in all(room.doors) do
			if not flow[mid(1, d.tx, 14) + mid(2, d.ty, 14) * 16] then ok = false end
		end
		if ok then
			place_crates()
			return
		end
	end
end

-- crates go where smashing saves walking. solid, so never required
crate_min_save = 4		-- min tiles saved
crate_max = 3			-- per room

function room_crates(d) return min(1 + d \ 4, crate_max) end

function place_crates()
	local pick = {}
	for ty = 2, 14 do
		for tx = 1, 14 do
			local t = mget(room.mx + tx, room.my + ty)
			if fget(t, 0) and (t < crate_base or t >= crate_base + crate_stages) then
				local best = 0
				for p in all({{-1, 0, 1, 0}, {0, -1, 0, 1}}) do
					local a = flow[tx + p[1] + (ty + p[2]) * 16]
					local b = flow[tx + p[3] + (ty + p[4]) * 16]
					if a and b then best = max(best, abs(a - b) - 1) end
				end
				if best >= crate_min_save then add(pick, tx + ty * 16) end
			end
		end
	end
	for i = 1, room_crates(depth) do
		if #pick == 0 then return end
		local k = rnd(pick)
		del(pick, k)
		mset(room.mx + k % 16, room.my + k \ 16, crate_base)
	end
end

function start_run()
	depth = 0
	descend()
end

function descend()
	depth += 1
	sound(0)
	max_depth = max(max_depth, depth)
	-- in through the right wall, walking left. a load forgets which way he faced
	x, y, facing, flipx = room.ex, room.ey, "side", true
	enter_battle()
end

-- depth dials. a room is waves of dead weights, each landing when the last
-- is down to one. its tokens are theirs, batched (prune)
function room_waves(d) return 2 + d \ 3 end
function wave_size(d) return 2 + d \ 4 end

-- 1 at depths 1-2, then one more every 3 depths. capped at the top attack
-- tier's damage, so that tier always prunes in one hit
function zombie_hp(d) return min(1 + d \ 3, tier_max + 1) end

function enter_battle()
	zombies, pending, dying, pops = {}, {}, {}, {}
	drops, batch, batch_t = {}, 0, 0
	-- a skill still running ends with the room it was used in, and so do a
	-- charge and a dodge
	beams, plan_t, decoy, ring_t, charge, dash_t, trail = {}, 0, nil, 0, 0, 0, {}
	build_layout()
	-- none left, so update_room lands the first wave this frame
	waves_left = room_waves(depth)
	show_banner("depth "..depth)
end

spawn_cap = 12		-- most at once, the flickering included
wave_near = 4		-- tiles on foot from him a wave lands, at least
wave_far = 7		-- and at most, where there's room
spawn_warn = 45		-- frames a dead weight flickers before it lands
spawn_gap = 8		-- frames more for each after the first in a wave
mark_col = 5

-- a wave lands round him, each one as far from the others as it can, so they
-- come from every side and not from behind. each flickers where it will land
-- first, so none appears without warning, and they land one by one. a wave is
-- its pending entries, so a kind of dead weight can go in each later
function spawn_wave(n)
	-- its warning, over anything on channel 3 but the door a room opens with
	if stat(49) != 0 then sound(44) end
	-- on foot from him, even with the subagent out: the next frame builds the
	-- field back to whatever they're after
	local ptx, pty = mid_tile(x, y)
	build_flow(ptx, pty)
	flow_at = nil
	local ring, far, got = {}, {}, {}
	for i in all(floor_tiles()) do
		local d = flow[i]
		if d >= wave_near then
			add(far, i)
			if d <= wave_far then add(ring, i) end
		end
	end
	if #ring < n then ring = far end
	for k = 1, n do
		if #zombies + #pending >= spawn_cap or #ring == 0 then return end
		-- the tile furthest from the nearest already placed, ties at random
		local b, bd = nil, -1
		for i in all(ring) do
			local d = 99
			for j in all(got) do
				d = min(d, max(abs(i % 16 - j % 16), abs(i \ 16 - j \ 16)))
			end
			d += rnd()
			if d > bd then b, bd = i, d end
		end
		add(got, b)
		del(ring, b)
		local px, py = tile_xy(b)
		add(pending, {x = px, y = py, t = spawn_warn + (k - 1) * spawn_gap})
	end
end

-- one lands when its time's up, unless he's standing on it: then it waits
-- for him to step off. it was placed clear of him; the warning is his fair
-- chance to keep away
function update_pending()
	for p in all(pending) do
		if p.t > 0 then
			p.t -= 1
		elseif not hit(x, y, p.x, p.y) then
			spawn_zombie(p.x, p.y)
			del(pending, p)
		end
	end
end

-- facing him, all one dark colour, blinking faster as it lands
function draw_mark(p)
	local b = p.t > 15 and 8 or 4
	if p.t % b < b / 2 then
		flat(mark_col)
		spr(18, p.x, p.y)
		pal()
	end
end

-- the next wave lands when the last is down to one, the flickering included.
-- the room is spent when there's none left to land and the last is pruned,
-- and the lock doors open. they're set every frame
door_open, door_locked = 133, 135

function update_room()
	if waves_left > 0 and #zombies + #pending <= 1 then
		waves_left -= 1
		spawn_wave(wave_size(depth))
	end
	local spent = waves_left == 0 and #zombies + #pending == 0
	-- the fanfare once, on the frame the last one goes
	if spent and not was_spent then sound(45) end
	was_spent = spent
	for d in all(room.doors) do
		if d.lock then
			mset(room.mx + d.tx, room.my + d.ty, spent and door_open or door_locked)
		end
	end
end

zero_speed = 3		-- px a frame: a room in about a second
zero_col = 12

-- the release's swing flies on from the blade as a beam. the first thing in
-- its path, up close or across the room, goes in one hit, a crate too. it's
-- claude's, so gem-in-eye's attack upgrades never reach it. fired again while
-- one is out, both fly: stamina is what limits it
function zero_shot()
	local sx, sy = sword_box()
	local dx, dy = sword_ofs()
	local b = {x = sx, y = sy, dx = dx / 8, dy = dy / 8}
	add(beams, b)
	beam_hit(b)
end

function update_beam()
	for b in all(beams) do
		b.x += b.dx * zero_speed
		b.y += b.dy * zero_speed
		beam_hit(b)
	end
end

-- the first dead weight it meets is pruned. a solid tile under its centre
-- stops it, and a crate there breaks. so does leaving the screen
function beam_hit(b)
	for z in all(zombies) do
		if hit(b.x, b.y, z.x, z.y) then
			prune(z)
			del(beams, b)
			return
		end
	end
	if not open_tile(mid_tile(b.x, b.y)) then
		hit_crate(crate_stages, b.x, b.y)
		del(beams, b)
	end
end

-- sprite 3, the side swing's blade, in blue with a hilt behind its guard. left
-- flips it, and up and down turn it, down 2px left so it leaves from the blade
function draw_beam(b)
	for i = -1, 7 do
		for j = 0, 7 do
			if i < 0 and j == 5 or i >= 0 and sget(24 + i, j) > 0 then
				local px, py = b.dx < 0 and 7 - i or i, j
				if b.dy != 0 then px, py = b.dy > 0 and j - 2 or j, b.dy < 0 and 7 - i or i end
				pset(b.x + px, b.y + py, zero_col)
			end
		end
	end
end

ring_frames = 8
ring_grow = 3		-- px a frame
ring_max = 24		-- px, its radius as it fades
ring_col = 11
compact_daze = 15	-- frames a dead weight stands, once the ring's gone

-- a ring grows out from him, and whatever it touches it carries out on its
-- edge. it fires even with nothing in reach, and again starts over. nothing is
-- pruned
function compact()
	ring_t = ring_frames
end

function ring_r() return ring_max - (ring_t - 1) * ring_grow end

-- a dead weight the ring touches goes to its edge, the way the ring grows: one
-- about on top of him, where that's no clear way, the way he faces. walls stop it
function update_ring()
	if ring_t == 0 then return end
	local r = ring_r() + 4
	for z in all(zombies) do
		local dx, dy = z.x - x, z.y - y
		if abs(dx) < r and abs(dy) < r then
			local d = sqrt(dx * dx + dy * dy)
			if d < r then
				local ux, uy = sword_ofs()
				ux, uy = ux / 8, uy / 8
				if d >= 4 then ux, uy = dx / d, dy / d end
				local nx, ny = mid(0, x + ux * r, 120), mid(0, y + uy * r, 120)
				if box_free(nx, z.y) then z.x = nx end
				if box_free(z.x, ny) then z.y = ny end
				z.daze = ring_t + compact_daze
			end
		end
	end
end

grep_speed = 6		-- px a frame: a room in about two thirds of a second

-- every drop, tokens too, flies to him, over walls and crates, and he picks
-- them up as if he'd walked there. it seeks a match first: each drop goes by
-- a dead weight (to), the nearest him that no other drop has, or once every
-- one has a drop, the nearest. with nothing there, nothing moves, but it's
-- still paid for
function grep()
	local taken = {}
	for d in all(drops) do
		d.pull, d.hits, d.to = true, {}
		local bd = 999
		for z in all(zombies) do
			local k = max(abs(z.x - x), abs(z.y - y)) + (taken[z] or 0)
			if k < bd then d.to, bd = z, k end
		end
		-- one with a drop counts as 500px further off
		if d.to then taken[d.to] = 500 end
	end
end

-- a pulled drop hurts each dead weight it passes through by 1, once (hits),
-- as a swing hurts each once: at 6px a frame it overlaps one for two frames or
-- more. 1, not the attack tier: claude's skills take none of gem-in-eye's
-- upgrades. once it's hurt its match, or the match is pruned (t), it comes to
-- him. what it prunes drops tokens that stay where they fall
function update_pull()
	for d in all(drops) do
		if d.pull then
			local t = d.to
			if t and (d.hits[t] or t.t) then t, d.to = nil end
			-- a step toward its match, or him. reaching him ends the pull
			local tx, ty = x, y
			if t then tx, ty = t.x, t.y end
			local dx, dy = tx - d.x, ty - d.y
			local k = max(abs(dx), abs(dy))
			if k <= grep_speed then
				d.x, d.y, d.pull = tx, ty, t
			else
				d.x += dx / k * grep_speed
				d.y += dy / k * grep_speed
			end
			for z in all(zombies) do
				if not d.hits[z] and hit(d.x, d.y, z.x, z.y) then
					d.hits[z] = true
					hurt_zombie(z, 1, true)
				end
			end
		end
	end
end

plan_frames = 60	-- frames frozen
plan_warn = 15		-- the last of them, blinking
plan_pal = split"1,5,13,5,5,6,7,5,9,5"	-- body 3 to lavender, the rest dark

-- every dead weight freezes, and any that land. one that's frozen can't hurt.
-- again, the freeze starts over
function plan_mode()
	plan_t = plan_frames
end

decoy_frames = 90	-- 3 seconds alone, less for every dead weight on it
decoy_warn = 15		-- the last of them, blinking
decoy_pal = split"1,2,3,4,4,9,10"	-- the knight's 5, 6 and 7 in claude's orange

-- a copy of him, in the pose he's in, where he stands. dead weights go for it
-- instead, even ones that land meanwhile, and drain it. it doesn't shield him.
-- there's one copy on loan: again, a new one takes the old one's place
function subagent()
	decoy = {x = x, y = y, t = decoy_frames, body = bodies[facing], fx = facing == "side" and flipx}
end

-- a frame a frame, and a frame more for every dead weight touching it
function update_decoy()
	local d = decoy
	if not d then return end
	d.t -= 1
	for z in all(zombies) do
		if hit(d.x, d.y, z.x, z.y) then d.t -= 1 end
	end
	if d.t <= 0 then decoy = nil end
end

-- standing, so its feet are sprite 48's
function draw_decoy(d)
	if d.t <= decoy_warn and d.t % 4 < 2 then return end
	pal(decoy_pal)
	draw_rows(d.body, d.x, d.y, d.fx, 0, 7)
	draw_rows(48, d.x, d.y, d.fx, 7, 1)
	pal()
end

-- what a full charge fires, by the equipped skill's name. it always fires and
-- is always paid for, even with nothing to act on, so a skill tried in an
-- empty room looks as it does in a fight. tests/skills.test.ts holds every
-- skill in skill_names to one of its own
skill_fx = {
	["zero-shot"] = zero_shot,
	["plan mode"] = plan_mode,
	["/compact"] = compact,
	subagent = subagent,
	grep = grep,
}

charge_frames = 15	-- held from the press to full: half a second

-- each skill's colour, bright and dim, by name as skill_fx is: its effect's
-- own colour. grep's is the token's yellow. the dims differ too, or two skills
-- would look alike for half of every pulse; grep's dark grey, since orange is
-- the subagent's. tests/skills.test.ts holds every skill to one
skill_glow = {
	["zero-shot"] = split"12,1",
	["plan mode"] = split"13,2",
	["/compact"] = split"11,3",
	subagent = split"9,4",
	grep = split"10,5",
}

-- the blade's pixels by facing, hilt to tip: the first's x and y from him, and
-- how many. the side's are facing right, and left mirrors them
blade_px = {side = split"9,5,5", down = split"3,8,5", up = split"5,-1,4"}

-- whether a charge would fire: a skill equipped, and the stamina for it
function can_fire()
	return skill > 0 and stamina >= skill_costs[skill]
end

-- held, the blade fills with the skill's colour from the hilt, then, full,
-- glows white-hot with the colour around it and past its tip, pulsing. only
-- for a skill that would fire, and drawn over the blade, which he blinks with
function draw_charge()
	if charge == 0 or not can_fire() or hurt % 4 >= 2 then return end
	local b, g = blade_px[facing], skill_glow[skill_names[skill]]
	local px, py, n, dx, dy = b[1], b[2], b[3], 0, facing == "up" and -1 or 1
	if facing == "side" then
		dx, dy = 1, 0
		if flipx then px, dx = 7 - px, -1 end
	end
	local full = charge >= charge_frames
	local c = (charge - charge_frames) % 8 < 4 and g[1] or g[2]
	for i = 0, n do
		local bx, by = x + px + dx * i, y + py + dy * i
		if full then
			if i < n then
				pset(bx, by, 7)
				pset(bx + dy, by + dx, c)
				pset(bx - dy, by - dx, c)
			else
				pset(bx, by, c)
			end
		elseif i < charge * n \ charge_frames then
			pset(bx, by, g[1])
		end
	end
end

-- >> shared: gemini.p8 and gemini_dungeon.p8 carry this section byte for
-- byte. it draws only from sprites 0-63, which are the same in both sheets.
-- tests/cart-bundle.test.ts holds both to that

-- the run's defaults. arrive() then overwrites them with what the other cart
-- carried over
function init_shared()
	-- vitality and stamina match their hud bars
	health_col = 8
	stamina_col = 11
	armor_col = 12
	attack_col = 9

	alive = true
	flipx = false
	facing = "side"
	speed = 1
	walk_t = 0
	attack = 0

	-- a tier counts upgrades bought, 0..tier_max. each adds one bar
	tier_max = 3
	health_base = 3
	stamina_base = 3
	health_tier = 0
	stamina_tier = 0

	-- armor does nothing yet. attack is damage, to crates and dead weights
	armor_tier = 0
	armor_look = 0	-- worn tier. the rating stays armor_tier
	attack_tier = 0
	attack_look = 0	-- likewise the sword

	vault_tier = 0
	vault_look = 0	-- the chest the hub shows

	health_max, health = 0, 0
	stamina_max, stamina = 0, 0
	apply_tiers()

	hurt = 0
	stamina_rate = 45	-- frames per stamina point
	stam_t = 0
	flash_t = 0		-- the stamina bar's flash, counting down

	num_gap = 3		-- px a count tucks toward its colon

	-- capped so the readout fits its corner
	token_max = 99
	token_digits = #tostr(token_max)

	bar_slots = max(health_base, stamina_base) + tier_max
	bar_w = bar_slots * 5 + 2	-- outline included

	-- sized for maxed bars so icons never move; the gutters absorb it
	icon_gap = 1
	stat_w = 8 + icon_gap + bar_w
	hud_gap = (128 - stat_w * 2 - (4 * (8 + token_digits) - num_gap - 1)) / 2
	local hx = 0
	health_x = hx + 8 + icon_gap
	hx += stat_w + hud_gap
	stamina_x = hx + 8 + icon_gap
	hx += stat_w + hud_gap
	token_hud_x = hx

	tokens = 0
	vault = 0		-- stash, safe from rollbacks
	pruned = 0
	rollbacks = 0
	max_depth = 0
	depth = 0		-- current room, from 1
	banner_t = 0
	banner_msg = ""
	frame = 0

	-- the hub's: whether claude has met you. it rides through the dungeon so
	-- a run doesn't reset it
	met = 0
	skills, skill = 0, 0	-- owned and equipped: see skill_names
	-- 1 when a rollback sends him home, so the hub plays its sound, not the
	-- door's. the hub sets it back to 0
	rolled = 0
	up0 = 0
end

-- 48 neutral, 49/50 tuck a foot in. only row 7, the feet, differs
walk_cycle = split"48,49,48,50"

-- head-on, a step lifts a foot instead
walk_cycle_ud = split"48,51,48,52"

walk_hold = 4		-- frames per step: one footfall per tile

-- button, dx, dy
pads = {{0, -1, 0}, {1, 1, 0}, {3, 0, 1}, {2, 0, -1}}

bodies = {side = 48, down = 11, up = 12}

-- armor 6, highlight 7, as in shelf art 8-10. blades are 7 too: drawn first
armor_pals = {[0] = split"6,7", split"3,11", split"8,14", split"10,7"}

-- hilt 4, blade 7, gem 8 (guard middle in 3, 29, 53, 54), as in art 4-6
sword_pals = {[0] = split"4,7,4", split"7,13,8", split"10,7,11", split"13,8,1"}

-- the down swing's wider stance has its own steps
swing_cycle = split"29,53,29,54"

-- dy: the blade's tile, which is also the hit box. feet: swing steps
swings = {
	down = {body = 29, blade = 45, dy = 8, feet = swing_cycle},
	up = {body = 44, blade = 28, dy = -8, feet = walk_cycle_ud},
}

function walk_set()
	local sw = attack > 0 and swings[facing]
	return sw and sw.feet or facing == "side" and walk_cycle or walk_cycle_ud
end

-- the hit box matches the drawn blade
function sword_ofs()
	local sw = swings[facing]
	if sw then return 0, sw.dy end
	return flipx and -8 or 8, 0
end

-- step frame for distance t along cycle c
function step_spr(c, t)
	return c[t \ walk_hold % #c + 1]
end

-- h rows of sprite n from row top: a body is rows 0-6, its feet row 7
function draw_rows(n, x, y, fx, top, h)
	sspr(n % 16 * 8, n \ 16 * 8 + top, 8, h, x, y + top, 8, h, fx)
end

-- you're never in a wall, so this only tests the leading edge
function move_player()
	local moved = false
	for p in all(pads) do
		local dx, dy = p[2] * speed, p[3] * speed
		if btn(p[1]) and box_free(x + dx, y + dy) then
			x += dx
			y += dy
			moved = true
		end
	end

	-- horizontal wins diagonals. from buttons, so you can turn at a wall
	if btn(⬅️) or btn(➡️) then
		facing = "side"
		flipx = not btn(➡️)
	elseif btn(⬇️) then
		facing = "down"
	elseif btn(⬆️) then
		facing = "up"
	end

	-- by distance so feet don't slide. wrapped: numbers top out at 32767
	walk_t = moved and (walk_t + 1) % (walk_hold * #walk_cycle) or 0
end

flash_frames = 17	-- three flashes, 3 frames on and 3 off
flash_col = 8

-- whether stamina covers n. if not, its bar flashes
function enough(n)
	if stamina >= n then return true end
	flash_t = flash_frames
	sound(2)
end

-- the sword is free: stamina pays only for skills
function swing()
	attack = 6
	sound(1)
end

-- stamina refills a point at a time; a swing and a hurt wear off
function tick_player()
	if stamina < stamina_max then
		stam_t += 1
		if stam_t >= stamina_rate then
			stamina += 1
			stam_t = 0
		end
	else
		stam_t = 0
	end
	if attack > 0 then attack -= 1 end
	if hurt > 0 then hurt -= 1 end
end

-- blinks while hurt
function draw_player()
	if hurt > 0 and hurt % 4 >= 2 then return end
	-- only the side view flips
	local sw, fx = attack > 0 and swings[facing], facing == "side" and flipx
	-- hilt and gem stay mapped for the body, which carries both
	local q = sword_pals[attack_look]
	pal(4, q[1])
	pal(7, q[2])
	pal(8, q[3])
	if sw then
		spr(sw.blade, x, y + sw.dy)
	elseif attack > 0 then
		spr(3, x + sword_ofs(), y, 1, 1, flipx)
	end
	local p = armor_pals[armor_look]
	pal(6, p[1])
	pal(7, p[2])
	draw_rows(sw and sw.body or attack > 0 and 2 or bodies[facing], x, y, fx, 0, 7)
	draw_rows(step_spr(walk_set(), walk_t), x, y, fx, 7, 1)
	pal()
end

function draw_hud()
	draw_bar(13, health_x, health, health_max, health_col)
	draw_bar(14, stamina_x, stamina, stamina_max, stamina_col, flash_t % 6 > 2 and flash_col)
	-- padded to the cap's width so the readout holds still
	local tv = tostr(tokens)
	while #tv < token_digits do tv = " "..tv end
	local tx = print("tokens: ", token_hud_x, 0, 10)
	print(tv, tx - num_gap, 0, 10)
end

-- centred on the screen, measured by printing off-screen (🅾️ is wide)
function centre(s, y, c)
	print(s, 64 - print(s, 0, -8) / 2, y, c)
end

-- bar lengths from tiers. a bar that grows refills; the other is untouched
function apply_tiers()
	local hmax = health_base + health_tier
	local smax = stamina_base + stamina_tier
	if hmax != health_max then health = hmax end
	if smax != stamina_max then stamina = smax end
	health_max = hmax
	stamina_max = smax
end

function draw_bar(icon, bx, n, nmax, col, edge)
	pal(7, col)
	spr(icon, bx - 8 - icon_gap, 0)
	pal()
	rect(bx, 0, bx + 1 + nmax * 5, 6, edge or 7)
	for i = 0, n - 1 do
		rectfill(bx + 2 + i * 5, 2, bx + 4 + i * 5, 4, col)
	end
end

banner_hold = 60	-- frames the room banner shows

function show_banner(msg)
	banner_msg = msg
	banner_t = banner_hold
end

-- room-relative: x,y are 0..127
function tile_at(px, py)
	return mget(room.mx + px \ 8, room.my + py \ 8)
end

-- is_solid is each cart's own: the hub's counts claude
function box_free(px, py)
	return not (is_solid(px, py) or is_solid(px + 7, py)
		or is_solid(px, py + 7) or is_solid(px + 7, py + 7))
end

function is_door(px, py)
	return fget(tile_at(px, py), 1)
end

-- the flag marks a door; the room's doors table says which
function door_at(px, py)
	if not is_door(px, py) then return end
	local tx, ty = px \ 8, py \ 8
	for d in all(room.doors) do
		if d.tx == tx and d.ty == ty then return d end
	end
end

-- claude's skills. an id is a place in this list. skills (a bitmask of the
-- owned) and skill (the equipped, 0 none) carry ids across load(), so add at
-- the end: inserting or removing one changes which skill an id means
skill_names = split"zero-shot,plan mode,/compact,subagent,grep"
skill_costs = split"3,3,2,3,2"	-- stamina per use

-- what crosses a load(), in the order of its param. split leaves "false" a
-- truthy string, so a flag here is 0/1. where you arrive is the door's job
carry = split"tokens,vault,pruned,rollbacks,max_depth,depth,health,health_max,stamina,stamina_max,health_tier,stamina_tier,armor_tier,armor_look,attack_tier,attack_look,vault_tier,vault_look,met,up,skills,skill,rolled"

-- effects play on channel 3, the one music(n, fade, 7) leaves free, each
-- cutting off the last. this section's are sfx 0 a door, 1 the swing and 2
-- short of stamina or tokens: each cart has its own sound, so both carry them
function sound(n) sfx(n, 3) end

-- time() restarts with each cart: up carries the uptime, up0 offsets it
function go(cart)
	up = up0 + time()
	local s = ""
	for k in all(carry) do s ..= tostr(_ENV[k]).."," end
	load(cart, nil, s)
end

-- true if another cart sent us here
function arrive()
	local v = split(stat(6))
	if #v < #carry then return end
	for i = 1, #carry do _ENV[carry[i]] = v[i] end
	up0 = up
	sound(0)
	return true
end
-- << shared

__gfx__
0000000000676660006766600000000000000000000000000000000000676660003b3330008e888000a7aaa00076660000766600077077000000770000000000
0000000000655550006555500000000000000000000000000000000000655550003555500085555000a555500055550000666600777777700007700000000000
0070070000666560006665600000000000000000000000000000000000666560003335300088858000aaa5a00065560000666600777777700077000000000000
0007700000666560006665600000000000000000000000000000000000666560003335300088858000aaa5a00065560000666600077777000777770000000000
00077000000550000605500040000000070000000a0000000d000000000550000005500000055000000550000005500000055000077777000007700004000000
0070070000676600006766648777770078ddddd0ab777770d188888000676600003b3300008e880000a7aa000067660000676600007770000077000044777770
00000000060660600006600040000000070000000a0000000d0000000606606003033030080880800a0aa0a00606606006066060000700000700000004000000
00000000005005000050050000000000000000000000000000000000005505000050550000505000000505000050050000500500000000000000000000000000
00088000003333300033330000333300000000cc00dddd00000bb000009a99900666600000000000000000000000000000000000007666000000000000000000
0038830000333330003333000033330000000c7c0dddddd000bbbb00009444406cc7c60000000000000000000000000000000000005555000000000000000000
03333330003a838000833800003333000000c7c0dd7dd7dd0b0000b0009994906c7cc60000000000000000000000000000000000006556000000000000000000
070330700033323000322300003333000c0c7c00dd7dd7ddbb0770bb009994906cccc60000000000000000000000000000000000006556000000000000000000
077337700003300000033000000330000cc7c000dd7dd7ddbb0770bb000440006cccc60000000000000000000000000000000700000550600000000000000000
0333333000044430034344300344343000cc0000dd7dd7dd0b0000b0009a99000666640000000000000000000000000000000700006666000000000000000000
033333300004400000044000000440000c0cc0000dddddd000bbbb00090990900000044000000000000000000000000000000700006460000000000000000000
03333330005005000050050000500500c000000000dddd00000bb000004004000000004400000000000000000000000000000700054845000000000000000000
00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000766600000700000000000000000000
00aaaa00007aaa000077aa0000a77a0000aa770000aaa70000aaaa0000aaaa0000aaaa0000aaaa0000aaaa000000000000666600000700000000000000000000
0aa99aa007a99aa007799aa00a779aa00aa77aa00aa977a00aa997700aa99a700aa99aa00aa99aa00aa99aa00000000000666600000700000000000000000000
0a9aa9a00a9aa9a0079aa9a0077aa9a00a77a9a00a9779a00a9a77a00a9aa7700a9aa9700a9aa9a00a9aa9a00000000000666640000700000000000000000000
0a9aa9a00a9aa9a00a9aa9a0079aa9a0077aa9a00a77a9a00a9779a00a9a77a00a9aa7700a9aa9700a9aa9a00000000000055400000700000000000000000000
0aa99aa00aa99aa00aa99aa00aa99aa007a99aa007799aa00a779aa00aa77aa00aa977a00aa997700aa99a700000000006676600000000000000000000000000
00aaaa0000aaaa0000aaaa0000aaaa0000aaaa0000aaaa00007aaa000077aa0000a77a0000aa770000aaa7000000000000066000000000000000000000000000
00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000500500000000000000000000000000
00676660006766600067666000676660006766600076660000766600000000000000000000000000000000000000000000000000000000000000000000000000
00655550006555500065555000655550006555500055550000555500000000000000000000000000000000000000000000000000000000000000000000000000
00666560006665600066656000666560006665600065560000655600000000000000000000000000000000000000000000000000000000000000000000000000
00666560006665600066656000666560006665600065560000655600000000000000000000000000000000000000000000000000000000000000000000000000
00055000000550000005500000055000000550000005506000055060000000000000000000000000000000000000000000000000000000000000000000000000
00676600006766000067660000676600006766000066660000666600000000000000000000000000000000000000000000000000000000000000000000000000
06066060060660600606606006066060060660600064600000646000000000000000000000000000000000000000000000000000000000000000000000000000
00500500000505000050500000000500005000000048450005484000000000000000000000000000000000000000000000000000000000000000000000000000
00000000000000000066660000000000000000000000000000666600000000000000000000000000006666000000000000000000000000000066660000000000
00000000000000066666666600000000000000000000000666666666000000000000000000000006666666660000000000000000000000066666666600000000
00000000000066666666600600000000000000000000666666666006000000000000000000006666666660060000000000000000000066666666600600000000
00000000006666666666000000000000000000000066666666660000000000000000000000666666666600000000000000000000006666666666000000000000
00000000066666666666600000000000000000000666666666666000000000000000000006666666666660000000000000000000066666666666600000000000
00000000666666666666666000000000000000006666666666666660000000000000000066666666666666600000000000000000666666666666666000000000
00000006666666666666666000000000000000066666666666666660000000000000000666666666666666600000000000000006666666666666666000000000
00000006666666666666666666600000000000066666666666666666666000000000000666666666666666666660000000000006666666666666666666600000
06666666666666666666666666666660066666666666666666666666666666600666666666666666666666666666666006666666666666666666666666666660
000000077733333333773333700000000000000777ffffffff77ffff700000000000000777ffffffff77ffff700000000000000777ffffffff77ffff70000000
0000000733333333333733337000000000000007fffffffffff7ffff7000000000000007fffffffffff7ffff7000000000000007fffffffffff7ffff70000000
00000033333383333333383330000000000000ffffffcffffffffcfff0000000000000ffffffcffffffffcfff0000000000000ffffffcffffffffcfff0000000
00000033333888333333888330000000000000fffffcccffffffcccff0000000000000fffffcccffffffcccff0000000000000fffffcccffffffcccff0000000
000000333388aa8333388aa830000000000000ffffcc77cffffcc77cf0000000000000ffffc77ccffffc77ccf0000000000000ffffc77ccffffc77ccf0000000
00000007733888333033888330000000000000077ffcccfff0ffcccff0000000000000077ffcccfff0ffcccff0000000000000077ffcccfff0ffcccff0000000
000000077733833330033833700000000000000777ffcffff00ffcff700000000000000777ffcffff00ffcff700000000000000777ffcffff00ffcff70000000
0000000777733333330033377000000000000007777fffffff00fff77000000000000007777fffffff00fff77000000000000007777fffffff00fff770000000
0000000077733333333033377000000000000000777ffffffff0fff77000000000000000777ffffffff0fff77000000000000000777ffffffff0fff770000000
0000000077733333330033377000000000000000777fffffff00fff77000000000000000777fffffff00fff77000000000000000777fffffff00fff770000000
00000000077777777777777700000000000000000777777777777777000000000000000007777777777777770000000000000000077777777777777700000000
000000000077733333333770000000000000000000777ff0000ff770000000000000000000777ffffffff770000000000000000000777ff0000ff77000000000
0000000000777732222377700000000000000000007777f0000f77700000000000000000007777f0000f77700000000000000000007777f0000f777000000000
00000000000777733337770000000000000000000007777ffff7770000000000000000000007777ffff7770000000000000000000007777ffff7770000000000
000000000000777733777000000000000000000000007777ff777000000000000000000000007777ff777000000000000000000000007777ff77700000000000
0000000000007777737770000000000000000000000077777f7770000000000000000000000077777f7770000000000000000000000077777f77700000000000
00000000000007777777000000000000000000000000077777770000000000000000000000000777777700000000000000000000000007777777000000000000
00000000000007777777000000000000000000000000077777770000000000000000000000000777777700000000000000000000000007777777000000000000
00000000000000777777000000000000000000000000007777770000000000000000000000000077777700000000000000000000000000777777000000000000
00000000000000077777000000000000000000000000000777770000000000000000000000000007777700000000000000000000000000077777000000000000
00000000000000007777000000000000000000000000000077770000000000000000000000000000777700000000000000000000000000007777000000000000
00000000000000000777000000000000000000000000000007770000000000000000000000000000077700000000000000000000000000000777000000000000
00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
ddd1dddd00000000dddd1ddddddddddd44400444dd1111dd44400444dd1111dd9999929999909299999092000000000000000000000000000000000000000000
55515555000000005555155555555555444004445144441544400444514444154444424444404244444042400000000000000000000000000000000000000000
55515555000000005555155555555555444004445444444544400444564444654444424444440244444402440000000000000000000000000000000000000000
11111111000000001111111111111111454004541444444145400454146446412222222222222222222222220000000000000000000000000000000000000000
ddddddd1000000001ddddddddddddddd45400454d4444a4d45400454d446644d9929999999299999992099990000000000000000000000000000000000000000
55555551000000001555555555555555444004445444444544400444544664454424444444244444442404440000000000000000000000000000000000000000
55555551000000001555555555555555444004445444444544400444546446454424444444244444442440440000000000000000000000000000000000000000
11111111000000001111111111111111444004441444444144400444164444612222222222222222222222020000000000000000000000000000000000000000
44444444444444444444440000000000000000000000000000000000000000002992992922222222222222222222220000000000000000000000000000000000
44999944449990444499904000000000000000000000000000000000000000002442442429999992299990922999909000000000000000000000000000000000
49499494494990944949909400000000000000000000000000000000000000002992992924244242242440422424404200000000000000000000000000000000
49944994499449044994490400000000000000000000000000000000000000002442442424422442244224022442240200000000000000000000000000000000
49944994499449044904490400000000000000000000000000000000000000002992992924422442244224022402240200000000000000000000000000000000
49499494494994944900949400000000000000000000000000000000000000002442442424244242242442422400424200000000000000000000000000000000
44999944449999444099994400000000000000000000000000000000000000002992992924444442244444422044444200000000000000000000000000000000
44444444444444444444444400000000000000000000000000000000000000002442442422222222222222222222222200000000000000000000000000000000
000000dd700000000000555555550000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00000ddd077700000005555555555000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0000ddd0078000000055555555555500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000ddd00070dd0000555555555555550000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
070dd000000ddd005555555555555555000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
078000000000ddd04444444444444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0777000000000ddd4444444444444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
70000000000000dd4444444444444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
70000000000000004444444444444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0700000000000dd04777744444477774000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
007770000000ddd04777741111477774000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00780000000ddd004777741111477774000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0070d00000ddd0004444441111444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00000d0070dd00004444441111444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000000d0080000004444441111444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0000000d707000004444441111444444000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
__gff__
0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0100010102020801010101000000000001010100000000000101010100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
__map__
8181818181818181818181818181818100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
8380808080808080808080808080808300000000000000000000000000000000838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083
8081818181818181818181818181818200000000000000000000000000000000808181818181818181818181818181828081818181818181818181818181818280818181818181818181818181818182808181818181818181818181818181828081818181818181808181818181818280818181818081818100800081818182
8081818081818181818181818181818200000000000000000000000000000000808181818080808080808082818181828081818181818181818181818181818280818181818181818181818181818182808181808181818181818181818181828081818181818181808181818181818280818181808081818100808081818182
8081818081818181818181818080818200000000000000000000000000000000808181818081818181818182818181828081818181818181818181810000818280818181818181818181818081818182808181808181818181818181808081828081818181818181808181818181818280818181808181818100008081818182
8081818081818181818181818181818200000000000000000000000000000000808181818081818181818182818181828081808080808080008080808080818280818181808081818181808080818182808181808181818181818181818181828081818080818181808181818081818280818181818181808281818181818182
8081818181818080808080818181818200000000000000000000000000000000808181818081818100818182818181828081818181818181000000000081818280818181808080808080808081818182808181818181808080808081818181828081818181818181828181818181818280808081818181808281810082828282
8081818181818081818180818181818200000000000000000000000000000000808181818181818100818181818181828081808080808080808080808080818280818181818181810081818081818182808181818181808181818081818181828081818181818181008181818181818280818181818181808281818181818182
8581818181818081818180818181818500000000000000000000000000000000858181818181818082818181818181858581818181818180828181818181818585818181818181810081818181818185858181818181808181818081818181858581818181818181008181818181818585818181818181808281818181818185
8081818181818081818180818181818200000000000000000000000000000000808181818181818082818181818181828081818181818180828181818181818280818181808181810081818181818182808181818181808181818081818181828081818181818181008181818181818280818181818181810081818181818182
8081818181818080818080818081818200000000000000000000000000000000808181818181818082818181818181828081808080808080808080008080818280818181808181810080808081818182808181818181808081808081808181828080808080808281008181818281818280818181818181000081818181008182
8081818181818181818181818081818200000000000000000000000000000000808181818181818082818181818181828081818181818181008181818181818280818181808181818181818181818182808181818181818181818181808181828081818181818181008181818181818280818181818180808080818181818182
8081818080808081818181818081818200000000000000000000000000000000808181818181818082818181818181828081808000808080808080808080818280818181808181818181818181818182808181808080808181818181808181828081818181818180808080818181818280818080808080818180808080808182
8081818181818181818181818081818200000000000000000000000000000000808181818181818181818181818181828081818181818181818181818181818280818181808080818181818181818182808181818181818181818181808181828081818181818181818181818181818280818000008181818181818181808182
8081818181818181818181818181818200000000000000000000000000000000808181818181818181818181818181828081818181818181818181818181818280818181818181818181818181818182808181818181818181818181818181828081818181818181818181818181818280818181818181818181818181818182
8380808080808080808080808080808300000000000000000000000000000000838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083
8380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083
8380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083
8081818081818081818181818181818280818181818181818181818181818182808181818181818181818181818181828081818181818181818181818181818280818181818181818181818181818182808181818181818181818181818181828081818181818180818181818181818280818181818181818181818181818182
8081818081818081818181818181818280818181818080808282828181818182808181818181818182828181818181828081818181818181818080808081818280818181818181818181818181818182808081808180818081808180818081828081818181818080808181818181818280818181818181818181818181818182
8081818081818081818181818181818280818181808000000000828200818182808182828282818182828282818181828081818181818181818181818081818280818181808281818182828281818182808181818181818081818181818181828081818181818181818181818181818280818180828181818181008082818182
8081818181818081818181818181818280818180800000008100008282818182808181828181818182828282818181828081828180808181818181818081818280818180808282818181818282818182808081808080818081808180818081828081818082818080808181818181818280818180828181818181818082818182
8081818181818081818181808181818280818080818181810081818182828182808181818081818182818181818181828081828181808081000081818081818280818080808282820081818181818182808181818181818181818180818181828081818082818180818181818181818280818181818181818181818181818182
8081818181818081818181808181818280818081818181810081818181828182808182828282818182818181818181828081828181818080000081818181818280818181818181810081808181828282808081808180818081808180818081828081818181818180818181818181818280818181818181818181818181818182
8581818181818081818181808181818585818181818181810081818181818185858181818181818282818181818181858581818181818180800081818181818585818181818181810081808181818185858181818181818181808181818181858581818181818180818181818181818585818181818181818181818181818185
8081818181818081818181808181818280818281818181810081818181808182808181818181818282818182808181828081828181818181808081818181818280818181818180810081808181828282808081808180818081808180818081828081818181818180818181818181818280818181818181818181818181818182
8081818181818081818181808180818280818082818181810081818180828182808181808080818082818182808181828081828181818181000081818181818280818181818180810081818181818182808181808181818181818181818181828081818181818180818181818181818280818181818181818181818181818182
8080808081818181818181808180818280818180828181818181818082818182808181818180818180828282808181828081828181818282818181818181818280818180808080818181818181818182808081808180818081808080818081828081818181818190818181808281818280818180828181818181818082818182
8081818181818181818181808181818280818181808281818181828281818182808181808080818181818080808181828081828181828281818080808081818280818181818180818181818282818182808181818181818181818181818181828081818181818180818181808281818280818180828181818181818082818182
8080808081818181818181808181818280818181818082808282828181818182808181808080818181818181818181828081818182828181818180808181818280818181818180818182828281818182808081808180818081808180818081828081818181818180818181818181818280818181008181818181818181818182
8081818181818181818181808181818280818181818181818181818181818182808181808080818181818181818181828081818181818181818181818181818280818181818181818181818181818182808181818181818181818181818181828081818181818180818181818181818280818181818181818181818181818182
8380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083838080808080808080808080808080838380808080808080808080808080808383808080808080808080808080808083
__sfx__
000504000c6530e1300d1310c12500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00030300326302d631286250000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000405000c3400c345000000c3400c345000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
010d00001a3401a3401a3451534015340153451a3401a3401d3401d3401d3451c3401c3401c3451a3401a3401934019340193451a3401a3401a3451c3401c3401534015340153401534215342153450000000000
010d00001d3401d3401d3451a3401a3401a34516340163401a3401a3401a3451d3401d3401d3451f3401f3401c3401c3401c3401c3421c3421c34519340193401534015340153401534215342153450000000000
010d00001a3401a3401a3451534015340153451a3401a3401d3401d3401d3451c3401c3401c3451a3401a3401934019340193451a3401a3401a3451d3401d3402134021340213402134221342213450000000000
010d00001f3401f3401f34522340223402234526340263402234022340223451f3401f3401f3451a3401a3401c3401c3401c3451d3401d3401d3451c3401c3401934019340193401934219342193450000000000
010d00000214002145021450214502140021450214502145021400214502145021450214002145021450214502140021450214502145021400214502145021450214002145021450214502140021450214502145
010d00000a1400a1450a1450a1450a1400a1450a1450a1450a1400a1450a1450a1450a1400a1450a1450a14509140091450914509145091400914509145091450914009145091450914509140091450914509145
010d00000714007145071450714507140071450714507145071400714507145071450714007145071450714509140091450914509145091400914509145091450914009145091450914509140091450914509145
010d000018053000003c6150000024645000003c615000001805300000180530000024645000003c6150000018053000003c6150000024645000003c615000001805300000180530000024645000003c61500000
010d000018053000003c6150000024645000003c615000001805300000180530000024645000003c6150000018053000003c6150000024645000003c615000002464524645246452464524655246552465524655
010d0000180533c6153c6253c61524645180533c62518053180533c6153c6253c61524645180533c6253c615180533c6153c6253c61524645180533c62518053180533c6153c6253c61524645180533c6253c615
010d0000180533c6153c6253c61524645180533c62518053180533c6153c6253c61524645180533c6253c61518053000003c6150000024645000003c615000002464524645246452464524655246552465524655
010d0000264402644026440264422644226445244402444026440264402644026445294402944029440294452844028440284402844228442284452644026440284402844028440284452b4402b4402b4402b445
010d00002d4402d4402d4402d4422d4422d4422d4422d4422d4422d4422d4422d4452b4402b440294402944028440284402844028442284422844529440294402644026440264402644226442264422644226445
010d00002b4402b4402b4402b4422b4422b445294402944026440264402644026445224402244022440224452744027440274402744227442274452644026440224402244022440224451f4401f4401f4401f445
010d00002144021440214402144525440254402544025445284402844028440284422844228442284422844529440294402944029445284402844028440284452544025440254402544521440214400000000000
010d00000a1400a14516140161450a1400a14516140161450a1400a14516140161450a1400a14516140161450c1400c14518140181450c1400c14518140181450c1400c14518140181450c1400c1451814018145
010d00000e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a1450e1400e1451a1401a145
010d0000071400714513140131450714007145131401314507140071451314013145071400714513140131450f1400f1451b1401b1450f1400f1451b1401b1450f1400f1451b1401b1450f1400f1451b1401b145
010d00000914009145151401514509140091451514015145091400914515140151450914009145151401514509140091451514015145091400914515140151450914009145151401514509140091451514015145
0002030018653133430e3350000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000c080026343293432d343303433234335343393433c343000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000304002d33032330323303233500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00040500260402a0402d0403204032045000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000208002143025430284302d43031430344303943039435000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00020200156430c335000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0003060013660106530c6530964305633026250000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000304003203039040390323902500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000203002462029631306250000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000804000e3300e335143301433500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00050700263302a3302d3303233032332323323233500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0003040018351123510c3400c63500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000a08001a24019241182411724116241152420e2420e235000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000206003c44037441304412b431244311f4250000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
0006060034730347322f7312873228732287250000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00040500096600c051180412403124025000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
000305002d34034345000002d32034325000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
00020800244302b4303043000000244302b4303043037435000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000
011a000000000000000000000000210202102021020210251f0201f0201d0201d0201c0201c0201c0201c0251a0201a02019020190201c0201c0201c0201c0251502015020150201502215022150221502215025
011a00000e5200e5251152011525155201552511520115250e5200e52511520115251552015525115201152509520095250d5200d52510520105250d5200d52509520095250d5200d52510520105250d5200d525
011a00000e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e12509120091200912009120091200912009120091200912009120091200912009120091200912009125
011a00002102021020210202102221022210251f0201f0201d0201d0201d0201d0221d0221d0221d0221d0251d0201d0201d0201d0221d0221d0251c0201c0201a0201a0201a0201a0221a0221a0221a0221a025
011a00001a0201a0201a0201a0251c0201c0201d0201d0201f0201f0201f0201f0221f0221f0221f0221f0251c0201c0201c0201c0221c0221c02519020190201502015020150201502215022150250000000000
011a00000e5200e5251152011525155201552511520115250e5200e5251152011525155201552511520115250a5200a5250e5200e52511520115250e5200e5250a5200a5250e5200e52511520115250e5200e525
011a000007520075250a5200a5250e5200e5250a5200a52507520075250a5200a5250e5200e5250a5200a52509520095250d5200d52510520105250d5200d52509520095250d5200d52510520105250d5200d525
011a00000e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1200e1250a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a1200a125
011a00000712007120071200712007120071200712007120071200712007120071200712007120071200712509120091200912009120091200912009120091200912009120091200912009120091200912009125
__music__
01 10141744
00 11151744
00 12141744
00 13161844
00 10141944
00 11151944
00 12141944
00 13161a44
00 1b1f1944
00 1c201944
00 1d211944
02 1e221a44
00 35363744
01 383a3c44
02 393b3d44
