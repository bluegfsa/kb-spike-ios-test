# -*- coding: utf-8 -*-
import os,time,json,base64,urllib.request,urllib.error
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
KEYID=os.environ["ASC_KEY_ID"]; ISS=os.environ["ASC_ISSUER_ID"]; P8=os.environ["ASC_KEY_P8"]
def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b'=')
key=serialization.load_pem_private_key(P8.encode(),password=None); now=int(time.time())
si=b64u(json.dumps({"alg":"ES256","kid":KEYID,"typ":"JWT"},separators=(",",":")).encode())+b"."+b64u(json.dumps({"iss":ISS,"iat":now,"exp":now+900,"aud":"appstoreconnect-v1"},separators=(",",":")).encode())
der=key.sign(si,ec.ECDSA(hashes.SHA256())); r,s=decode_dss_signature(der)
TOK=(si+b"."+b64u(r.to_bytes(32,"big")+s.to_bytes(32,"big"))).decode()
def get(path):
    req=urllib.request.Request("https://api.appstoreconnect.apple.com"+path,headers={"Authorization":"Bearer "+TOK})
    try:
        with urllib.request.urlopen(req,timeout=40) as x: return x.status,json.load(x)
    except urllib.error.HTTPError as e: return e.code,e.read().decode("utf-8","ignore")[:200]
    except Exception as e: return -1,str(e)
def dec(i):
    try:
        p=i+"="*(-len(i)%4); return json.loads(base64.urlsafe_b64decode(p.encode()))
    except Exception: return {}
APPS=[("词桥输入法","6838559017"),("Vocabridge","6838559237")]
print("=== ASC 详细查询", time.strftime("%Y-%m-%d %H:%M:%S"),"===")
for label,aid in APPS:
    print("####",label,aid)
    stb,bs=get("/v1/builds?filter[app]="+aid+"&sort=-uploadedDate&limit=8")
    if stb==200:
        for bld in bs.get("data",[]):
            ba=bld["attributes"]
            print("  BUILD version=",ba.get("version"),"state=",ba.get("processingState"),"usesNonExemptEncryption=",ba.get("usesNonExemptEncryption"),"uploaded=",ba.get("uploadedDate"))
    else: print("  builds err",stb,bs)
    st,v=get("/v1/apps/"+aid+"/appStoreVersions?limit=5")
    if st==200:
        for it in v.get("data",[]):
            va=it["attributes"]
            print("  VER",va.get("versionString"),"state=",va.get("appStoreState"),"appVersionState=",va.get("appVersionState"))
        vid=v["data"][0]["id"] if v.get("data") else None
        if vid:
            st3,rs=get("/v1/apps/"+aid+"/reviewSubmissions?limit=3")
            if st3==200:
                for rsm in rs.get("data",[]):
                    sid=rsm["id"]; print("   submission",sid,"state=",rsm["attributes"].get("state"),"submitted=",rsm["attributes"].get("submittedDate"))
                    sti,items=get("/v1/reviewSubmissions/"+sid+"/items?limit=50")
                    if sti==200:
                        for itm in items.get("data",[]):
                            print("     ITEM",itm.get("type"),"state=",itm.get("attributes",{}).get("state"))
    else: print("  ver err",st,v)
    # 销售范围：是否含 CHN + 状态
    st2,av=get("/v1/apps/"+aid+"/appAvailabilityV2?include=territoryAvailabilities")
    if st2==200 and isinstance(av,dict):
        inc=av.get("included",[]); total=av.get("data",{}).get("relationships",{}).get("territoryAvailabilities",{}).get("meta",{})
        found=[]
        for it in inc:
            t=dec(it.get("id","")).get("t")
            if t=="CHN":
                found.append(it.get("attributes",{}))
        print("  TERR total=",total.get("paging",{}).get("total"),"CHN_in_page=",bool(found),"CHN_attrs=",json.dumps(found,ensure_ascii=False))
    else: print("  terr err",st2,av)
