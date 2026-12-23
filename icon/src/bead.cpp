// bead.cpp: a small path tracer for the icon: a button of dyed glass lying on the icon's plate.
// bead OUT W SPP key=value...   writes W*W*4 floats (linear RGB, coverage of the glass). One unit = one point of the 1024 canvas; z up, camera straight above.
// Nothing shines by itself: all light is the room's (a soft sky, brighter from above the screen, as the system lights its icons).
// BODY: a disc R with a rounded edge and a domed top. dens: how strong the glass is dyed; the dye follows the Color Picker's wheel, its white centre = undyed glass.
// milk: scattering per point inside the glass. rough: surface roughness (0 polished, .3 meeting-room glass). core: an enamel layer with the wheel under the clear glass.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <vector>
#include <atomic>
#include <string>
#include <map>
using namespace std; typedef float F; map<string,F> P;
F R=410,H,RC,DOME,ROUGH,MILK,DENS,CORE,CZ,CR,AZ,AH,AB,PLATE,SATP,KEY,SKY,G0,AR,CLEARARROW,LIFT,SATK,MINSAT,FRONT,MW,MH,MR,MO,MROUGH,MSAT,MET,BR,BT,BCH,ARO,BARE,FLOOR,LOWK,CWHITE,FILM,DYEZ,DR,DG,DB,BOWL,BEDR,HZ,WX,POL,LOWP,UY,UZ,KE,KS,BARR,BARG,BARB;
vector<F> AS(1024*1024); F HT[361][3];
struct V{F x,y,z;}; V operator+(V a,V b){return{a.x+b.x,a.y+b.y,a.z+b.z};} V operator*(V a,F s){return{a.x*s,a.y*s,a.z*s};} F dot(V a,V b){return a.x*b.x+a.y*b.y+a.z*b.z;}
V nrm(V a){return a*(1/sqrt(dot(a,a)));}
struct Rn{uint64_t s;F u(){s^=s<<13;s^=s>>7;s^=s<<17;return (s>>40)/16777216.f;}};
F arr2(F x,F y){F a=x+511.5f,b=y+511.5f; a=min(max(a,0.f),1022.9f);b=min(max(b,0.f),1022.9f);int i=a,j=b;a-=i;b-=j;const F*q=&AS[j*1024+i];return (q[0]*(1-a)+q[1]*a)*(1-b)+(q[1024]*(1-a)+q[1025]*a)*b;}
F body0(V p){F r=hypot(p.x,p.y),t=min(r/R,1.f),top=DOME*(t*t);F qz=(p.z>LIFT+H?p.z-LIFT-H+top:LIFT+H-p.z)-H+RC,qx=r-R+RC,mx=max(qx,0.f),mz=max(qz,0.f);const F e=2.4f;
  if(p.z<LIFT+H){F w=r-R,b=LIFT-p.z;return (w>0&&b>0?sqrt(w*w+b*b):max(w,b))*.9f;}   // below the middle a straight wall and a flat foot: a rounded foot let the bed stick out of the glass and drew a ring
  F l=mx==0?mz:mz==0?mx:pow(pow(mx,e)+pow(mz,e),1/e); return (l+min(max(qx,qz),0.f)-RC)*.9f;}
F ext(F d,F z,F z0,F h,F b){F qz=fabs(z-z0)-h+b,qx=d+b,mx=max(qx,0.f),mz=max(qz,0.f);return sqrt(mx*mx+mz*mz)+min(max(qx,qz),0.f)-b;}
// METAL. The button is one turned piece of titanium, its film coloured round the circle (anodising); the arrow is milled through the film to the bare metal.
F cut(V p){F d=arr2(p.x,p.y);return max(d+(FLOOR+BCH-p.z)*0,FLOOR-p.z);}
F body(V p){F b=body0(p);if(MET<=0)return b;F c=arr2(p.x,p.y),f=FLOOR-p.z,q=max(c,f),e=(c+BCH+ (LIFT+2*H-DOME*.12f-p.z)*0);(void)e;F ch=(c-(p.z-(LIFT+2*H-BCH)))*.7071f;q=min(q,max(ch,f));return max(b,-q)*.8f;}
F arrow(V p){if(AH<=0)return 1e9;if(AZ>0)return ext(arr2(p.x,p.y),p.z,AZ,AH,AB);F t=(p.x*p.x+p.y*p.y)/(CR*CR);return ext(arr2(p.x,p.y),p.z-BOWL*t,CZ+CORE,AH,AB)*.7f;}   // az=0: the minus is enamelled on the bed and follows its curve
F ring(V p){if(MW<=0)return 1e9;F r=hypot(p.x,p.y),m=MO-MW/2,qx=fabs(r-m)-MW/2+MR,qz=fabs(p.z-LIFT-MH)-MH+MR,a=max(qx,0.f),b=max(qz,0.f);return sqrt(a*a+b*b)+min(max(qx,qz),0.f)-MR;}   // the bezel: a rounded band of anodised metal
F core(V p){if(CORE<=0)return 1e9;F r=hypot(p.x,p.y),t=r/CR;return ext(r-CR,p.z-BOWL*t*t,CZ,CORE,min(CORE,5.f))*(BOWL>0?.7f:1);}
template<class T>V grad(T g,V p){const F e=.5;return nrm({g({p.x+e,p.y,p.z})-g({p.x-e,p.y,p.z}),g({p.x,p.y+e,p.z})-g({p.x,p.y-e,p.z}),g({p.x,p.y,p.z+e})-g({p.x,p.y,p.z-e})});}
void tint(F x,F y,F*c){c[0]=DR;c[1]=DG;c[2]=DB;}
// The room: a soft sky, one wide window above the screen (KEY, edge KE..KE+KS, stretched sideways by WX), and the desk's weaker light from below (LOWK). pol: what the camera sees
// mirrored in the front of the glass; a polarising filter there leaves only the windows (POL), since the mirrored sky lay on the colour as a milky veil and ended in a ring.
F step(F k){k=k<0?0:k>1?1:k;return k*k*(3-2*k);}
F room(V d,bool pol){V q=nrm(V{d.x*WX,d.y,d.z});F a=step((-q.y*UY+q.z*UZ-KE)/KS),b=step((q.y*UY+q.z*UZ-KE)/KS);if(pol)return POL*(KEY*a+LOWP*b);
  F z=max(d.z,0.f);z*=z;z*=z;z*=z;F up=-d.y*UY+d.z*UZ;return SKY*(.72f+.28f*up)*(1-FRONT*z)+KEY*a+LOWK*b;}
V cosd(V n,Rn&g){F a=6.2831853f*g.u(),u=2*g.u()-1,s=sqrt(1-u*u);return nrm(n+V{s*cos(a),s*sin(a),u}*.999f);}
V rough(V n,F al,Rn&g){if(al<=0)return n;F u=g.u(),a=6.2831853f*g.u(),c=sqrt((1-u)/(1+(al*al-1)*u)),s=sqrt(max(0.f,1-c*c));V t=fabs(n.z)<.9?V{-n.y,n.x,0}:V{0,-n.z,n.y};t=nrm(t);V b{n.y*t.z-n.z*t.y,n.z*t.x-n.x*t.z,n.x*t.y-n.y*t.x};return nrm(t*(s*cos(a))+b*(s*sin(a))+n*c);}
void path(V p,V d,Rn&g,F*L,F&cov){
  F w[3]={1,1,1};L[0]=L[1]=L[2]=0;cov=0;bool in=false,pol=false;
  for(int ev=0;ev<90;ev++){
    F t=0;int hit=0;F fly=in&&MILK>0?-log(max(g.u(),1e-7f))/MILK:1e9; F c0[3];
    if(!in){ F tp=d.z<0?(0-p.z)/d.z:1e9; 
      for(int k=0;k<400;k++){V q=p+d*t;F s=body(q),m=ring(q);if(m<.02f){hit=6;break;}if(s<.02f){hit=1;break;}s=min(s,m);t+=s;if(t>=tp){t=tp;hit=4;break;}if((q.z>2*max(H,MH)+LIFT+80&&d.z>0)||t>3000)break;} if(!hit&&tp<1e8){t=tp;hit=4;} }
    else { for(int k=0;k<500;k++){V q=p+d*t;F b=-body(q),a=arrow(q),c=core(q);if(b<.02f){hit=1;break;}if(a<.02f){hit=2;break;}if(c<.02f){hit=3;break;}t+=max(min(b,min(a,c)),.02f);if(t>fly){t=fly;hit=5;break;}} }
    V q=p+d*t;
    if(in&&DENS>0){F za=min(p.z,q.z),zb=max(p.z,q.z),fr=zb<=DYEZ?1:za>=DYEZ?0:(DYEZ-za)/(zb-za);   // cased glass: dyed below DYEZ, clear above, so the arrow lies in clear glass and stays white
      tint((p.x+q.x)/2,(p.y+q.y)/2,c0);for(int k=0;k<3;k++)w[k]*=pow(max(c0[k],1e-4f),DENS*fr*t/200);}
    p=q;
    if(!hit){F e=room(d,pol);for(int k=0;k<3;k++)L[k]+=w[k]*e;return;}
    if(hit==4&&pol)return;
    if(hit==4){for(int k=0;k<3;k++)w[k]*=PLATE;p.z=.03f;d=cosd({0,0,1},g);}
    else if(hit==5){F gg=G0,u=g.u(),c=gg==0?1-2*u:(1+gg*gg-pow((1-gg*gg)/(1-gg+2*gg*u),2))/(2*gg),s=sqrt(max(0.f,1-c*c)),a=6.2831853f*g.u();V t1=fabs(d.z)<.9?nrm(V{-d.y,d.x,0}):nrm(V{0,-d.z,d.y});V b{d.y*t1.z-d.z*t1.y,d.z*t1.x-d.x*t1.z,d.x*t1.y-d.y*t1.x};d=nrm(t1*(s*cos(a))+b*(s*sin(a))+d*c);}
    else if(hit==6){if(ev==0)cov=1;V n=grad(ring,p),h=rough(n,MROUGH,g);F c=-dot(d,h);if(c<=0){h=n;c=max(-dot(d,n),1e-3f);}d=nrm(d+h*(2*c));if(dot(d,n)<0)d=nrm(d+n*(-2*dot(d,n)));
      F a=atan2(-p.y,p.x)*57.29578f;if(a<0)a+=360;int i=min((int)a,359);F fr=pow(1-c,5);for(int k=0;k<3;k++){F q=.06f+.86f*HT[i][k];q=.80f+(q-.80f)*MSAT;w[k]*=q+(1-q)*fr;}p=p+n*.06f;}
    else if(hit==2){V n=grad(arrow,p);const F bar[3]={BARR,BARG,BARB};for(int k=0;k<3;k++)w[k]*=bar[k];p=p+n*.06f;d=cosd(n,g);}
    else if(hit==3){V n=grad(core,p);tint(p.x,p.y,c0);for(int k=0;k<3;k++)w[k]*=CWHITE>0?CWHITE:.94f*c0[k];p=p+n*.06f;d=cosd(n,g);}
    else if(MET>0){V n=grad(body,p);if(ev==0)cov=1;F r=hypot(p.x,p.y);bool bare=body0(p)<-1.2f;V h;
      if(bare)h=rough(n,BARE,g);else{V ra=nrm(V{p.x,p.y,0}+V{1e-3f,0,0}),ta{-ra.y,ra.x,0};ra=nrm(ra+n*(-dot(ra,n)));   // turned on a lathe: fine rings, so light spreads across them and draws the rays of a watch dial
        F u=g.u(),a=6.2831853f*g.u(),q=sqrt(u/(1-min(u,.999f)));h=nrm(n+ra*(BR*q*cos(a))+ta*(BT*q*sin(a)));}
      F c=-dot(d,h);if(c<=0){h=n;c=max(-dot(d,n),1e-3f);}d=nrm(d+h*(2*c));if(dot(d,n)<0)d=nrm(d+n*(-2*dot(d,n)));
      tint(p.x,p.y,c0);F fr=pow(1-c,5);for(int k=0;k<3;k++){F q=bare?ARO:.03f+.90f*pow(c0[k],FILM);w[k]*=q+(1-q)*fr;}p=p+n*.06f;}
    else {V n=grad(body,p);if(ev==0)cov=1; V m=in?n*-1:n; // m looks at the ray
      F al=ROUGH; if(n.z<.1f&&p.z<LIFT+H*.5f)al=ROUGH; V h=rough(m,al,g);F c=-dot(d,h);if(c<=0){h=m;c=max(-dot(d,m),1e-3f);}
      F n1=in?1.5:1,n2=in?1:1.5,eta=n1/n2,k=1-eta*eta*(1-c*c),f=1;if(k>0){F ct=sqrt(k),a=(n1*c-n2*ct)/(n1*c+n2*ct),b=(n1*ct-n2*c)/(n1*ct+n2*c);f=(a*a+b*b)/2;}
      if(g.u()<f){if(ev==0)pol=true;d=nrm(d+h*(2*c));if(dot(d,m)<0)d=nrm(d+m*(-2*dot(d,m)));p=p+m*.06f;}else{d=nrm(d*eta+h*(eta*c-sqrt(k)));if(dot(d,m)>0)d=nrm(d+m*(-2*dot(d,m)));p=p+m*-.06f;in=!in;}}
    F mx=max(w[0],max(w[1],w[2]));if(mx<1e-3f)return;if(ev>6&&mx<.5f){if(g.u()>mx*2)return;for(int k=0;k<3;k++)w[k]/=mx*2;}
  }}
int main(int c,char**v){int W=atoi(v[2]),S=atoi(v[3]);for(int i=4;i<c;i++){string s=v[i];auto e=s.find('=');P[s.substr(0,e)]=atof(s.substr(e+1).c_str());}
  auto g=[&](const char*k,F d){return P.count(k)?P[k]:d;};
  H=g("h",95);RC=g("rc",90);DOME=g("dome",40);ROUGH=g("rough",0);MILK=g("milk",0);DENS=g("dens",1);CORE=g("core",0);CZ=g("cz",20);CR=g("cr",380);AZ=g("az",100);AH=g("ah",16);AB=g("ab",12);PLATE=g("plate",.9);SATP=g("satp",1);SATK=g("satk",1);MINSAT=g("minsat",0);KEY=g("key",1);SKY=g("sky",1);G0=g("g",0);AR=g("ar",.95);LIFT=g("lift",3);FRONT=g("front",.85);MW=g("mw",0);MH=g("mh",80);MR=g("mr",20);MO=g("mo",410);MROUGH=g("mrough",.12);MSAT=g("msat",1);R=g("r",410);MET=g("met",0);CWHITE=g("cwhite",0);FILM=g("film",1);DYEZ=g("dyez",1e9);DR=g("dr",.985);DG=g("dg",.80);DB=g("db",.06);BOWL=g("bowl",0);UZ=g("uz",.6);HZ=g("hz",0);WX=g("wx",1);POL=g("pol",1);LOWP=g("lowp",0);UY=sqrt(1-UZ*UZ);KE=g("ke",.8);KS=g("ks",.16);BARR=g("barr",.40);BARG=g("barg",.05);BARB=g("barb",.01);BR=g("br",.4);BT=g("bt",.06);BCH=g("bch",7);ARO=g("aro",.86);BARE=g("bare",.35);FLOOR=g("floor",100);LOWK=g("lowk",0);
  {F bw=g("bw",.559f)*R,bh=g("bh",.134f)*R;for(int j=0;j<1024;j++)for(int i=0;i<1024;i++){F x=max((F)fabs(i-511.5f)-(bw-bh),0.f),y=j-511.5f;AS[j*1024+i]=sqrt(x*x+y*y)-bh;}}FILE*f;
  vector<F>b(W*W*4);atomic<int>row{0};vector<thread>th;F st=1024.f/W;
  for(unsigned k=0;k<thread::hardware_concurrency();k++)th.emplace_back([&]{int j;while((j=row++)<W){Rn r{0x9E3779B97F4A7C15ull*(j+1)};for(int i=0;i<10;i++)r.u();for(int i=0;i<W;i++){double a[4]={0,0,0,0};for(int s=0;s<S;s++){F L[3],cv;path({(i+r.u())*st-512,(j+r.u())*st-512,2*max(H,MH)+LIFT+20},{0,0,-1},r,L,cv);for(int q=0;q<3;q++)a[q]+=min(L[q],6.f);a[3]+=cv;}for(int q=0;q<4;q++)b[(j*W+i)*4+q]=a[q]/S;}}});
  for(auto&t:th)t.join();f=fopen(v[1],"wb");fwrite(&b[0],4,b.size(),f);fclose(f);}  // nosemgrep (the picture file named by whoever runs this drawing tool by hand)
