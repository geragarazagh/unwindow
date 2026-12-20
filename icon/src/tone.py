# tone.py: traced light -> picture.
import numpy as np
enc=lambda x:np.where(x<=.0031308,x*12.92,1.055*np.maximum(x,1e-9)**(1/2.4)-.055)
def tone(L,ex):
    x=L*ex; m=x.max(-1,keepdims=True); n=np.where(m>.75,.75+.25*(1-np.exp(-(m-.75)/.25)),m); c=x/np.maximum(m,1e-6)     # a shoulder on the brightest channel: the hue stays, nothing clips per channel (that turned the pool lemon)
    b=np.clip(c[...,2:]-.04,0,1); c=np.concatenate([c[...,:1],np.minimum(c[...,1:2]+.95*b,1),c[...,2:]*.8],-1)      # blue comes only with the mirrored windows: there the colour leans to lemon, as in AppKit's crescents (255 254 110), not to peach
    over=np.clip((m-1)/2.2,0,1)*.35; c=c*(1-over)+over                                             # only far over white does it pale
    sat=(1-c.min(-1,keepdims=True)); g=np.clip(n/.95,0,1)**(.16*sat); c=np.concatenate([c[...,:1],c[...,1:2]*g,c[...,2:]*g],-1)      # dyed glass goes amber, not olive, where less light is left
    return enc(np.clip(c*n,0,1))
