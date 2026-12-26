import assert from "node:assert/strict"
import fs from "node:fs"
const data = fs.readFileSync("Assets/films.json","utf8").trim()
const films = JSON.parse(data)
assert.equal(new Set(films.map(f=>f.id)).size,6)
assert.equal(films.length,6)
for (const f of films) {
  assert.ok(f.id && f.title)
  for (const [k,lo,hi] of [["grain",0,1],["halo",0,1],["bloom",0,1],["fade",0,.25],
      ["saturation",0,2],["contrast",.4,2],["rgb",.5,1.5],["shadows",-.25,.25]]) {
    const list=["rgb","shadows"].includes(k)
    if(list) assert.equal(f[k].length,3)
    for(const x of list?f[k]:[f[k]]) assert(Number.isFinite(x)&&x>=lo&&x<=hi,k)
  }
}
const page=fs.readFileSync("Studio.html","utf8")
assert(page.includes("const stock = "+data), "Update Studio.html from Assets/films.json")
const fn=page.split("/*curve*/")[1]
const cube=new Function(fn+"\nreturn curve")()
for(const f of films) {
  let previous=-1
  for(let i=0;i<=256;i++) {
    const [r,g,b]=cube(i/256,i/256,i/256,f)
    assert(r>=previous && r<1.001)
    previous=r
    if(f.saturation===0) assert(r===g&&g===b)
  }
  for(let r=0;r<=32;r++)for(let g=0;g<=32;g++)for(let b=0;b<=32;b++){
    assert(cube(r/32,g/32,b/32,f).every(x=>Number.isFinite(x)&&x>=0&&x<=1))
  }
}
console.log("6 recipes, 215622 cube entries, monotonic gray ramps and shared asset check passed")
