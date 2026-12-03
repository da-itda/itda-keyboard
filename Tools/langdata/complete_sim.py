#!/usr/bin/env python3
# 한국어 단어 자동완성 시뮬레이션: 개발 기록의 한글 단어를 시간 순으로 다시 쳐 보며,
# 키마다 1등 후보가 확실(확률 >= 기준)하면 띄웠다고 보고 맞힘·틀림·아낀 키를 셈.
# 사용: python3 -I Tools/langdata/complete_sim.py LangPacks/ko-en/ko.words ~/Library/Logs/keyboard-itda/typing-dev.jsonl 0.8 3
import json, re, sys, bisect, collections
CHO="rRseEfaqQtTdwWczxvg"
JUNG=["k","o","i","O","j","p","u","P","h","hk","ho","hl","y","n","nj","np","nl","b","m","ml","l"]
JONG=["","r","R","rt","s","sw","sg","e","f","fr","fa","fq","ft","fx","fv","fg","a","q","qt","t","T","d","w","c","z","x","v","g"]
def keys(w):
    out=[]
    for ch in w:
        c=ord(ch)-0xAC00
        if not 0<=c<11172: return None
        out.append(CHO[c//588]+JUNG[(c%588)//28]+JONG[c%28])
    return "".join(out)
hangul=re.compile(r'^[가-힣]{2,}$')
# general
gen={}
for line in open(sys.argv[1],encoding='utf-8'):
    w,_,n=line.rstrip('\n').partition('\t')
    if hangul.match(w):
        k=keys(w)
        if k and (k not in gen or gen[k][1]<float(n)): gen[k]=(w,float(n))
gk=sorted(gen); 
def gen_cands(p):
    i=bisect.bisect_left(gk,p); out=[]
    while i<len(gk) and gk[i].startswith(p) and len(out)<4000:
        out.append((gen[gk[i]][0],gen[gk[i]][1])); i+=1
    return out
# words typed
events=[]
for line in open(sys.argv[2],encoding='utf-8'):
    if '"단어"' not in line: continue
    d=json.loads(line)
    r=d.get('result','').strip().strip('.,!?~"\'()')
    if not hangul.match(r): continue
    if d.get('app','') in ('com.apple.TextEdit',): continue
    slot=d.get('app','?')+('|t' if d.get('terminal') else '')
    prev=d.get('line','').strip().split()
    prev=prev[-2] if len(prev)>=2 else ''
    events.append((d['t'],slot,r,prev))
print('한글 단어', len(events), '기간', events[0][0][:10], '~', events[-1][0][:10])
pref_all=collections.defaultdict(collections.Counter)
pref_slot=collections.defaultdict(collections.Counter)
pref_bi=collections.defaultdict(collections.Counter)
TH=float(sys.argv[3]) if len(sys.argv)>3 else 0.6
MINK=int(sys.argv[4]) if len(sys.argv)>4 else 2
models=['일반만','내 기록만','섞음','섞음+앞단어']
stat={m:collections.Counter() for m in models}
def best(dist):
    tot=sum(dist.values())
    if tot<=0: return None,0
    w,v=max(dist.items(),key=lambda x:x[1]); return w,v/tot
for t,slot,w,prev in events:
    k=keys(w)
    for m in models: stat[m]['words']+=1; stat[m]['keys']+=len(k)
    done={m:False for m in models}
    for i in range(MINK,len(k)):
        p=k[:i]
        g=collections.Counter(); 
        for gw,gn in gen_cands(p): g[gw]+=gn
        pa=pref_all.get(p,collections.Counter()); ps=pref_slot.get((slot,p),collections.Counter()); pb=pref_bi.get((prev,p),collections.Counter())
        dists={}
        gt=sum(g.values()) or 1
        dists['일반만']={x:v/gt for x,v in g.items()}
        def norm(c):
            s=sum(c.values()); return ({x:v/s for x,v in c.items()},s)
        A,na=norm(pa); Sd,ns=norm(ps); B,nb=norm(pb)
        dists['내 기록만']={x:0.5*A.get(x,0)+0.5*Sd.get(x,0) for x in set(A)|set(Sd)} if na else {}
        lam=na/(na+3)
        mix=collections.Counter()
        for x,v in dists['일반만'].items(): mix[x]+=(1-lam)*v
        pers=dists['내 기록만']
        for x,v in pers.items(): mix[x]+=lam*v
        dists['섞음']=mix
        mb=collections.Counter(mix)
        if nb:
            lb=nb/(nb+2)
            mb=collections.Counter({x:(1-lb)*v for x,v in mix.items()})
            for x,v in B.items(): mb[x]+=lb*v
        dists['섞음+앞단어']=mb
        for m in models:
            if done[m]: continue
            bw,pr=best(dists[m])
            if bw and pr>=TH and keys(bw)!=p:
                stat[m]['shown']+=1
                if bw==w:
                    stat[m]['hit']+=1; stat[m]['saved']+=len(k)-i; done[m]=True
                else: stat[m]['wrong']+=1
    pref_all_upd=[k[:i] for i in range(1,len(k)+1)]
    for p in pref_all_upd:
        pref_all[p][w]+=1; pref_slot[(slot,p)][w]+=1; pref_bi[(prev,p)][w]+=1
print(f'기준: 1등 후보 확률 ≥ {TH}, {MINK}키부터')
for m in models:
    s=stat[m]
    print(f"{m:8} 맞힌 단어 {s['hit']/s['words']*100:5.1f}%  아낀 키(Tab 뺌) {(s['saved']-s['hit'])/s['keys']*100:5.1f}%  뜬 후보 중 틀림 {s['wrong']/max(s['shown'],1)*100:5.1f}%  (단어당 틀린 후보 {s['wrong']/s['words']:.2f}개)")
