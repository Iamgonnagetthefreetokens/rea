#!/usr/bin/env python3
"""Every exported model: unpack its data like the client does and evaluate ~24 poses of each
animation with Anim.lua; fails on Lua errors, NaN/inf values or missing sheet cuts.

    python tests/test_models.py
"""
import os, sys
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import pathlib, re, base64, zstandard, math, time
from lupa import lua51
L=lua51.LuaRuntime(unpack_returned_tuples=True)
L.execute("Color3 = { new = function(r, g, b) return { r, g, b } end }")
Anim=L.execute(pathlib.Path('src/shared/BattleCats/Anim.lua').read_text())
check=L.eval('''function(Anim, model)
  Anim.prepare(model)
  local bad, frames, maxParts = 0, 0, 0
  for ai = 1, #model.a do
    local n = Anim.length(model, ai)
    local step = math.max(1, math.floor(n / 24))
    local f = 0
    while f < n do
      local d = Anim.pose(model, ai, f, ai ~= 3)
      frames = frames + 1
      if #d > maxParts then maxParts = #d end
      for _, p in ipairs(d) do
        for _, k in ipairs({"cx","cy","w","h","rot","op"}) do
          local v = p[k]
          if v ~= v or v == math.huge or v == -math.huge then bad = bad + 1 end
        end
        if not model.cuts[p.cut] then bad = bad + 1 end
      end
      f = f + step
    end
  end
  model.poses = {}
  return bad, frames, maxParts
end''')
D=zstandard.ZstdDecompressor()
sys.path.insert(0, '..')
import bc_roblox_sprites
def unpack(t):
    return bc_roblox_sprites.unb85(t) if t.startswith('~') else base64.b64decode(t)
t0=time.time(); n=0; errs=[]; worst=0; tot_frames=0
for p in sorted(pathlib.Path('src/server/SpriteData').glob('*.lua')):
    s=p.read_text()
    for key, md in re.findall(r'\["([^"]+)"\]=\{md="([^"]*)"',s):
        secs=bc_roblox_sprites.model_sections(D.decompress(unpack(md)))
        m=L.table_from({'c':L.table_from(secs[0]),'p':L.table_from(secs[1]),'i':L.table_from(secs[2]),
            'cf':L.table_from(secs[3]) if secs[3] else False,'sw':secs[4][0],'sh':secs[4][1],
            'cs':secs[4][2] if len(secs[4])>2 else 6,
            'a':L.table_from([L.table_from(a) for a in secs[5:]])})
        try:
            bad,frames,mp=check(Anim,m)
            tot_frames+=frames; worst=max(worst,mp)
            if bad: errs.append((key,'bad values',bad))
        except Exception as e:
            errs.append((key,str(e)[:200]))
        n+=1
print(n,'models', tot_frames,'poses', 'max parts drawn', worst, 'errors', len(errs), round(time.time()-t0,1),'s')
for e in errs[:10]: print(e)
sys.exit(1 if errs else 0)
