# pack.py OUT.icon NAME EXPOSURE: the traced button (buf/NAME-{l,d}.f32) into an Icon Composer document.
# The button is opaque in the layer (its light already passed through it); outside it the layer holds only what it does to the plate: shadow and thrown colour,
# solved as the thinnest layer that turns the system's plate into the traced one.
import numpy as np, os, sys; from PIL import Image; from scipy.ndimage import gaussian_filter as gf
from tone import tone,enc
def den(x):                                          # bilateral on the encoded picture: the tracer's grain goes, edges stay
    n=np.zeros_like(x); w=np.zeros(x.shape[:2]+(1,)); blur=sum(np.roll(x,(i,j),(0,1)) for i in(-1,0,1) for j in(-1,0,1))/9
    for i in range(-5,6):
        for j in range(-5,6):
            y=np.roll(x,(i,j),(0,1)); yb=np.roll(blur,(i,j),(0,1)); k=np.exp(-((yb-blur)**2).sum(-1,keepdims=True)/.0030-(i*i+j*j)/18); n+=k*y; w+=k
    return n/w
yy,xx=np.mgrid[:1024,:1024]-511.5; r=np.hypot(xx,yy)
def traced(n,m,ex):
    b=np.fromfile(f'buf/{n}-{m}.f32','f4').reshape(1024,1024,4).astype(float); L,A=b[...,:3],b[...,3]
    c=den(tone(L,ex)); P={'l':.90,'d':.0105}[m]; un=np.concatenate([L[:40,:40].reshape(-1,3),L[:40,-40:].reshape(-1,3),L[-40:,:40].reshape(-1,3),L[-40:,-40:].reshape(-1,3)]).mean()
    o=((A<.001)&(r>418)).astype(float); q=np.stack([gf(L[...,i]*o,7) for i in range(3)],-1)/np.maximum(gf(o,7),1e-6)[...,None]
    q=q/un; q=np.minimum(q.mean(-1,keepdims=True)*.65+q*.35,1)                        # only its shadow, faintly amber: the light it throws back on the plate read as a glow, and a button does not glow
    T=enc(np.clip(P*q,0,1)); B=float(enc(np.array(P))); a=np.maximum((B-T)/B,(T-B)/(1-B)).max(-1); a=np.clip(a-.012,0,1)*np.clip((505-r)/60,0,1); sc=np.clip(B+(T-B)/np.maximum(a,1e-3)[...,None],0,1)
    from scipy.ndimage import map_coordinates as mc, gaussian_filter1d as g1
    n_=4096; tt=np.arange(n_)/n_*2*np.pi; R0=404.; rg=np.stack([g1(np.mean([mc(c[...,k_],[511.5+q_*np.sin(tt),511.5+q_*np.cos(tt)],order=1) for q_ in(R0-2,R0-1,R0)],0),14,mode='wrap') for k_ in range(3)],-1)
    ri=rg[np.round(np.arctan2(yy,xx)/(2*np.pi)*n_).astype(int)%n_]; f=np.clip((r-(R0-3))/4,0,1)[...,None]; c=c*(1-f)+ri*f      # the last 6 points carried out from inside and smoothed round the circle: the traced edge is a comb of single rays
    e=np.clip(410-r+.5,0,1); al=e+a*(1-e)
    return (c*e[...,None]+sc*(a*(1-e))[...,None])/np.maximum(al,1e-4)[...,None],al,e
def save(p,c,a): rng=np.random.default_rng(1); Image.fromarray((np.clip(np.dstack([c+(rng.random((1024,1024,1))-.5)/255,a]),0,1)*255+.5).astype('uint8')).save(p)
o,name,ex=sys.argv[1],sys.argv[2],float(sys.argv[3]); A=o+'/Assets'; os.makedirs(A,exist_ok=True); S={m:traced(name,m,ex) for m in 'ld'}
for m,f in(('l','light'),('d','dark')): save(f'{A}/{f}.png',*S[m][:2])
c,al,e=S['d']; Y=c@np.array([.25,.60,.15]); bar=c[...,1]<.42; body=e>.5; y=np.clip((Y-np.median(Y[body&~bar]))*1.1+.86,0,1); q=np.hypot(np.maximum(np.abs(xx)-(.559-.134)*410,0),yy)-.134*410; m=np.clip(.5-q,0,1)      # Mono: a light button, the minus dark
save(f'{A}/tinted.png',np.repeat((y*(1-m)+.16*m)[...,None],3,-1),e)
