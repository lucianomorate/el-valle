import sys,numpy as np
from PIL import Image,ImageFilter
src=sys.argv[1];out=sys.argv[2]
im=np.asarray(Image.open(src).convert('RGB')).astype(np.float64)/255
def srgb2lin(c):return np.where(c<=0.04045,c/12.92,((c+0.055)/1.055)**2.4)
def lin2srgb(c):return np.where(c<=0.0031308,c*12.92,1.055*np.clip(c,0,None)**(1/2.4)-0.055)
M=np.array([[0.4124,0.3576,0.1805],[0.2126,0.7152,0.0722],[0.0193,0.1192,0.9505]]);Mi=np.linalg.inv(M)
W=np.array([0.95047,1.0,1.08883])
def f(t):return np.where(t>0.008856,np.cbrt(t),7.787*t+16/116)
def fi(t):return np.where(t>0.2069,t**3,(t-16/116)/7.787)
def rgb2lab(rgb):
    xyz=srgb2lin(rgb)@M.T/W;fx,fy,fz=f(xyz[...,0]),f(xyz[...,1]),f(xyz[...,2])
    return np.stack([116*fy-16,500*(fx-fy),200*(fy-fz)],-1)
def lab2rgb(lab):
    fy=(lab[...,0]+16)/116;fx=fy+lab[...,1]/500;fz=fy-lab[...,2]/200
    xyz=np.stack([fi(fx),fi(fy),fi(fz)],-1)*W
    return np.clip(lin2srgb(xyz@Mi.T),0,1)
# mask (v3: per-row silhouette spans, so folds/shadows are always inside; leaves excluded)
H,Wd=im.shape[:2];yy,xx=np.mgrid[0:H,0:Wd]
lab=rgb2lab(im);L,A,B=lab[...,0],lab[...,1],lab[...,2]
def dil(m,r=1):
    o=m.copy()
    for dy in range(-r,r+1):
        for dx in range(-r,r+1):
            o|=np.roll(np.roll(m,dy,0),dx,1)
    return o
cand=(A>0.5)&(A<14)&((B>16.5)|((L>70)&(B>9)))&(L>8)&(L<93)   # fabric, not warm wall shadow
core=(A<-0.8)&(xx<340)&(yy>240)&(yy<800)
leaf=dil(core,1)|(dil(core,3)&(A<1.0))|(dil(core,7)&(A<3)&(B<17)&(L>58))   # olive leaves incl. sunlit pale leaves
def medf(v,r=6):
    o=v.copy()
    for i in range(len(v)):
        w=v[max(0,i-r):i+r+1];w=w[~np.isnan(w)]
        o[i]=np.median(w) if len(w) else np.nan
    return o
mask=np.zeros((H,Wd),bool);partial=np.zeros((H,Wd),bool)
LABs=np.stack([np.asarray(Image.fromarray(np.clip(ch*2+128,0,255).astype(np.uint8)).filter(ImageFilter.BoxBlur(1))).astype(np.float64) for ch in (L-50,A,B)],-1)/2
Ls=np.asarray(Image.fromarray(np.clip(L*2.5,0,255).astype(np.uint8)).filter(ImageFilter.BoxBlur(1))).astype(np.float64)/2.5
WT=np.array([0.25,1,1])
def firstfab(seq):
    px=seq*WT;oc=np.median(px[:4],0);inn=np.median(px[-8:],0)
    if np.linalg.norm(oc-inn)<4: return None
    isf=np.linalg.norm(px-inn,axis=1)<np.linalg.norm(px-oc,axis=1)
    for i in range(len(px)-2):
        if isf[i] and isf[i+1] and isf[i+2]: return i
    return None
for (x0,x1,y0,y1) in [(180,490,30,1010),(548,826,70,1000)]:
    lo=np.full(H,np.nan);hi=np.full(H,np.nan)
    for y in range(y0,y1):
        cols=np.where(cand[y,x0:x1])[0]
        if len(cols)>40: lo[y]=x0+np.percentile(cols,1.5);hi[y]=x0+np.percentile(cols,98.5)
    lo=medf(lo);hi=medf(hi)
    # curtain sides are near-straight: robust quadratic fit, clamp spikes (pot, bench, window gap)
    for v in (lo,hi):
        ys=np.where(~np.isnan(v))[0]
        for _ in range(3):
            c=np.polyfit(ys,v[ys],2);r=np.abs(v[ys]-np.polyval(c,ys));ys=ys[r<np.percentile(r,80)+1]
        fit=np.polyval(c,np.arange(H));ok=~np.isnan(v)
        v[ok]=np.clip(v[ok],fit[ok]-5,fit[ok]+5)
    # refine each side to the real fabric/outside boundary: per row, 2-class split between the
    # outside colour (wall/window) and the fabric colour; chroma weighs more than lightness so the
    # sunlit fabric edge is not mistaken for the white wall
    for v,side in ((lo,-1),(hi,1)):
        ok=np.where(~np.isnan(v))[0];ref=v.copy()
        for y in ok:
            c0=int(round(ref[y]))
            xs=np.arange(c0-12,c0+13)[::-side]          # ordered outside -> inside
            i=firstfab(LABs[y,xs])
            if i is not None: v[y]=xs[i]
        v[ok]=medf(v[ok],7)
    # column-wise top/bottom of the fabric (heading follows the rod's slope, hem follows the floor)
    sub=((A>0.5)&(B>7)&(L>4))[y0:y1,x0:x1]
    top=np.full(x1-x0,np.nan);bot=np.full(x1-x0,np.nan)
    for i in range(x1-x0):
        r=np.where(sub[:,i])[0]
        if len(r)>30: top[i]=y0+np.percentile(r,0.3);bot[i]=y0+np.percentile(r,99.7)
    top=medf(top,3);bot=medf(bot,3)
    for i in range(x1-x0):
        x=x0+i
        if np.isnan(top[i]): continue
        ys=np.arange(int(top[i])-10,int(top[i])+14)         # above -> below
        j=firstfab(LABs[ys,x]);top[i]=ys[j] if j is not None else top[i]
        ys=np.arange(int(bot[i])+10,int(bot[i])-14,-1)       # below -> above
        ys=ys[ys<H]
        j=firstfab(LABs[ys,x]);bot[i]=ys[j] if j is not None else bot[i]
    top=medf(top,2);bot=medf(bot,2)
    for y in range(y0,y1):
        if np.isnan(lo[y]): continue
        a,b=int(round(lo[y])),int(round(hi[y]))+1
        for x in range(a,b):
            t=top[x-x0];u=bot[x-x0]
            if not np.isnan(t) and t<=y<=u: mask[y,x]=True
# sunlit fabric edge (bright but warm) that the split left out: grow into it
for _ in range(3): mask|=dil(mask,1)&(B>11)&(A>0.8)&(L>62)
# drop clearly-outside pixels (white wall / floor / window: light and nearly neutral) touching the outside
outside=(B<10)&(L>60)
m2=mask&~outside
bg=~m2;seed=np.zeros_like(bg);seed[0,:]=seed[-1,:]=seed[:,0]=seed[:,-1]=True;seed&=bg
while True:
    n=dil(seed,1)&bg
    if n.sum()==seed.sum():break
    seed=n
mask=(m2|(~seed&mask))     # interior highlights stay, outside-connected light pixels go
# remove thin spurs (sill, pot) below the heading: opening r=2
opened=dil(~dil(~mask,2),2)
mask=np.where(yy>150,mask&opened,mask)
# heading rim / hem contact shadow: pull the top and bottom boundary in by 1px
vert=mask&np.roll(mask,1,0)&np.roll(mask,-1,0)
mask=np.where(yy<140,vert,mask)
mask&=~((yy>960)&(xx>740)&(L>45)&(B<15.5))   # floor shadow under the right hem is not fabric
mask&=~leaf
mimg=Image.fromarray((mask*255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.7))
m=np.asarray(mimg).astype(np.float64)/255
m=m*~leaf
Image.fromarray((m*255).astype(np.uint8)).save('mask.png')
sel=mask
Lm=lab[...,0][sel].mean();am=lab[...,1][sel].mean();bm=lab[...,2][sel].mean()
print('mean lab',Lm,am,bm,'mask px',sel.sum())
COL={'Beige':None,'Blanco':(236,232,222),'Gris':(150,148,144),'Terracota':(184,70,31),'Negro':(46,42,39),'Azul':(63,94,122),'Verde':(94,127,90)}
for name,c in COL.items():
    if c is None: res=im
    else:
        t=rgb2lab(np.array(c,dtype=np.float64)/255)
        k=0.55 if t[0]<35 else (0.75 if t[0]>85 else 1.0)
        nl=lab.copy()
        nl[...,0]=t[0]+(lab[...,0]-Lm)*k
        nl[...,1]=t[1]+(lab[...,1]-am)*0.4
        nl[...,2]=t[2]+(lab[...,2]-bm)*0.4
        rec=lab2rgb(nl)
        res=im*(1-m[...,None])+rec*m[...,None]
    Image.fromarray((res*255).round().astype(np.uint8)).resize((900,900),Image.LANCZOS).save(f'{out}/cortina-{name}.webp',quality=78)
