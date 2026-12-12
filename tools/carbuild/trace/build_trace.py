import json, numpy as np, cv2
U='/mnt/user-data/uploads/'
out={}
gs=cv2.cvtColor(cv2.imread(U+'bae0744e-image.png'),cv2.COLOR_BGR2GRAY).astype(float)
d=json.load(open('side_seam.json')); x0=d['x0']; roof=np.array(d['roof']); bot=np.array(d['bot'])
xs=np.arange(x0,x0+len(bot)); h=(xs>=900)&(xs<=1015); bot[h]=np.interp(xs[h],xs[~h],bot[~h])
top=roof+1.0
dark=np.array([gs[int(t)+1:int(b),x].mean() if b-t>=3 else 999 for x,t,b in zip(xs,top,bot)])
ok=(dark<75)|((xs>=1040)&(bot-top>=2))
i0=np.argmax(ok); i1=len(ok)-1-np.argmax(ok[::-1]); sel=slice(i0,i1+1)
X=xs[sel]; T=top[sel]; B=np.maximum(bot[sel],T)
out['side']=[[float(x),float(t)] for x,t in zip(X[::2],T[::2])]+[[float(x),float(b)] for x,b in zip(X[::-2],B[::-2])]
print('side cols',X[0],X[-1])
out['rear']=[[float(a),float(b)] for a,b in json.load(open('rear_glass.png.json'))[::2]]
f=json.load(open('front_seam.json')); xs=np.array(f['xs']); top=np.array(f['top']); sb=np.array(f['seam'])
hid=(xs>=393)&(xs<=580); b=sb.copy()
for i in np.nonzero(hid)[0]:
    m=1089-xs[i]
    if m>580 and m<=xs[-1]: b[i]=sb[xs==m][0]
still=hid&~(1089-xs>580); b[still]=np.interp(xs[still],xs[~still],b[~still])
out['front']=[[float(x),float(t)] for x,t in zip(xs[::2],top[::2])]+[[float(x)+1,float(v)] for x,v in zip(xs[::-2],b[::-2])]
V=np.array(json.load(open('vent.json'))); n=len(V)
V=np.array([V[[(i+k)%n for k in range(-2,3)]].mean(0) for i in range(n)])
out['vent']=V[::3].round(2).tolist()
out['fin']=[[float(a),float(b)] for a,b in json.load(open('fin_user.json')) if b<200][::2]
json.dump(out,open('/home/claude/driftmaestro/tools/carbuild/specs/nsx_trace.json','w'))
print({k:len(v) for k,v in out.items()})
for k,f_ in [('side','bae0744e'),('rear','792c9daf'),('front','f56370d3')]:
    im=cv2.imread(U+f_+'-image.png'); P=np.array(out[k]); cv2.polylines(im,[np.round(P*4).astype(np.int32)],True,(0,255,255),1,cv2.LINE_AA,shift=2)
    if k=='side':
        cv2.polylines(im,[np.round(np.array(out['vent'])*4).astype(np.int32)],True,(0,255,255),1,cv2.LINE_AA,shift=2)
        cv2.polylines(im,[np.round(np.array(out['fin'])*4).astype(np.int32)],False,(255,0,255),1,cv2.LINE_AA,shift=2)
    cv2.imwrite(f'chk_{k}.png',im)
