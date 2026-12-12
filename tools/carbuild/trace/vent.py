import cv2, numpy as np, json, sys
pen=float(sys.argv[1])
im=cv2.imread('/mnt/user-data/uploads/bae0744e-image.png'); g=cv2.GaussianBlur(cv2.cvtColor(im,cv2.COLOR_BGR2GRAY),(3,3),0).astype(np.float32)
door={y:590+int(np.argmin(g[y,590:625])) for y in range(240,350)}
cx,cy=560,292
A=720; R=np.arange(8,85,0.5); ang=np.linspace(0,2*np.pi,A,endpoint=False)
X=cx+np.outer(np.cos(ang),R); Y=cy+np.outer(np.sin(ang),R)
P=cv2.remap(g,X.astype(np.float32),Y.astype(np.float32),cv2.INTER_LINEAR)
D=np.gradient(P,axis=1)
right=(np.cos(ang)>0.2)[:,None]
cost=np.where(right,-np.abs(D),-D)
dx=np.array([[door.get(int(round(y)),999) for y in row] for row in Y]); cost[X>dx-5]=1e6
A_,N=cost.shape; INF=1e9; best=None; step=2
for start in range(0,N,3):
    C=np.full((A_,N),INF); B=np.zeros((A_,N),int); C[0,start]=cost[0,start]
    for i in range(1,A_):
        for d in range(-step,step+1):
            sh=np.roll(C[i-1],d)+pen*abs(d)
            if d>0: sh[:d]=INF
            if d<0: sh[d:]=INF
            m=sh+cost[i]<C[i]; C[i][m]=(sh+cost[i])[m]; B[i][m]=(np.arange(N)-d)[m]
    end=np.arange(max(0,start-step),min(N,start+step+1)); e=end[np.argmin(C[-1,end])]
    if best is None or C[-1,e]<best[0]:
        path=np.zeros(A_,int); path[-1]=e
        for i in range(A_-1,0,-1): path[i-1]=B[i,path[i]]
        best=(C[-1,e],path)
r=R[best[1]]; pts=np.stack([cx+r*np.cos(ang),cy+r*np.sin(ang)],1)
json.dump(pts.tolist(),open('vent.json','w'))
v=im.copy(); cv2.polylines(v,[np.round(pts*4).astype(np.int32)],True,(0,255,255),1,cv2.LINE_AA,shift=2)
cv2.imwrite(f'vent_dp{pen}.png',cv2.resize(v[240:350,495:645],None,fx=4,fy=4,interpolation=cv2.INTER_CUBIC))
