-- A small world catalogue written by hand for the tests (synthetic names
-- and numbers; never the real data). Same shape as the pack
-- scripts/build-world-pack.py writes (addon/AzerothCapital_World/WorldData.lua).
AzerothCapitalWorldData = {
format=1,build="1.60.1.71309",oldest="1.60.1.70000",builds=2,collected="2026-12-10",
credit={it="Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco",en="World data: Efficient Games (CC BY 4.0), selected and merged across game builds"},
attribution="Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/).",
V={
-- An Alliance merchant: a fang, Peacebloom, a pattern in limited supply.
[990601]={"Demo Merchant A",1429,412,655,1,"1.60.1.71309",{990502,40,1,0,2447,100,1,0,990504,4000,1,3}},
-- A Horde one, cheaper: not for an Alliance character.
[990602]={"Demo Merchant H",1429,500,500,2,"1.60.1.71309",{2447,50,1,0}},
-- Either side, cheaper still, but seen under an older build.
[990603]={"Demo Merchant N",1436,300,300,0,"1.60.1.70000",{2447,60,1,0}},
-- Either side: Silverleaf by five.
[990604]={"Demo Merchant B",1436,320,410,0,"1.60.1.71309",{765,150,5,0}},
},
T={
[990651]={"Demo Trainer",1429,420,660,1,"alchemy",0,0},
},
W={
-- A wolf at the character's level: 40 windows, a fifth of 50 solo corpses empty, 10s a window in coins.
c990701={"Demo Wolf",1429,400,600,36,38,40,50,10,50,40,40000,40,0,0,0},
c990702={"Demo Elite",1429,300,300,37,37,30,30,0,30,30,90000,30,1,0,0},
c990703={"Demo Kobold",1429,100,100,10,12,25,25,0,25,25,2500,25,0,0,0},
c990704={"Demo Ogre",1436,550,450,39,40,20,20,0,20,20,50000,20,0,0,0},
c990705={"Demo Spider",1429,700,700,37,38,6,6,0,6,6,600,6,0,0,0},
o990801={"Demo Herb Node",1429,500,500,0,0,40,0,0,40,0,0,0,0,1,0},
f1429={"",1429,734,751,0,0,19,0,0,19,0,0,0,0,0,0},
s990701={"Demo Wolf",1429,400,600,36,38,12,0,0,12,0,0,0,0,0,0},
},
S={
[990502]={"c990701",30,40,30,0,"c990704",1,20,1,0},
[2447]={"o990801",38,40,60,0},
[765]={"c990705",1,6,1,0},
[990505]={"s990701",12,12,18,0},
[990506]={"c990704",3,20,3,1},
},
F={
[1429]={"c990701",400,600,"c990702",300,300,"c990703",100,100,"c990705",700,700,"f1429",734,751,"o990801",500,500},
[1436]={"c990704",550,450},
},
D={
c990701={990502,30,30},
c990702={990502,10,10},
c990703={990502,5,5},
c990704={990502,1,1},
c990705={765,1,1},
o990801={2447,38,60},
f1429={990503,13,13},
},
Z={
[1429]={1436,1453},
[1436]={1429},
},
}
