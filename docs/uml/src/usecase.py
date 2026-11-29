import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Ellipse, FancyBboxPatch
import math
plt.rcParams["font.family"]="DejaVu Sans"
fig,ax=plt.subplots(figsize=(13,11.5)); ax.set_xlim(-2.6,12.6); ax.set_ylim(-1.0,11.6); ax.axis("off"); ax.set_aspect("equal")
H=0.8; uc={}
def U(k,x,y,t,w=2.6,fs=9.5):
    uc[k]=(x,y,w,H); ax.add_patch(Ellipse((x,y),w,H,fc="#F3F7FC",ec="#2F5D8A",lw=1.3,zorder=3))
    ax.text(x,y,t,ha="center",va="center",fontsize=fs,zorder=4)
def edgept(k,tx,ty):
    x,y,w,h=uc[k]; a,b=w/2,h/2; dx,dy=tx-x,ty-y; t=1/math.sqrt((dx/a)**2+(dy/b)**2); return x+dx*t,y+dy*t
def actor(x,y,name):
    k=dict(color="black",lw=2,zorder=5)
    ax.add_patch(plt.Circle((x,y+0.55),0.17,fill=False,**k)); ax.plot([x,x],[y+0.38,y-0.15],**k)
    ax.plot([x-0.3,x+0.3],[y+0.2,y+0.2],**k); ax.plot([x,x-0.25],[y-0.15,y-0.55],**k); ax.plot([x,x+0.25],[y-0.15,y-0.55],**k)
    ax.text(x,y-0.75,name,ha="center",va="top",fontsize=11)
def assoc(k,ax_,ay):
    px,py=edgept(k,ax_,ay); ax.plot([ax_,px],[ay,py],color="black",lw=1,zorder=2)
def dep(a,b,label,lx=0,ly=0.05):
    x1,y1=edgept(a,uc[b][0],uc[b][1]); x2,y2=edgept(b,uc[a][0],uc[a][1])
    ax.annotate("",xy=(x2,y2),xytext=(x1,y1),arrowprops=dict(arrowstyle="->",ls="--",lw=1.1,color="#333",mutation_scale=14),zorder=2)
    ax.text((x1+x2)/2+lx,(y1+y2)/2+ly,label,ha="center",va="bottom",fontsize=8.5,color="#222",bbox=dict(fc="white",ec="none",pad=0.5),zorder=4)
ax.add_patch(FancyBboxPatch((2.25,-0.65),8.4,11.75,boxstyle="round,pad=0,rounding_size=0.25",fc="none",ec="#444",lw=1.4,zorder=1))
ax.text(6.45,10.75,"PoshTerm",ha="center",va="center",fontsize=14,weight="bold")
left=[("ai","Отримати команду\nза описом (AI)"),("tabs","Керувати вкладками\n(нова, split, закрити)"),
      ("exe","Запустити\nвиконуваний файл"),("run","Виконати команду\nPowerShell"),("help","Переглянути довідку\nдо команди"),
      ("hist","Переглянути / знайти\nв історії команд"),("theme","Застосувати\nготову тему"),
      ("colors","Налаштувати кольори\nсинтаксису"),("prof","Налаштувати фон,\nшрифт, розмір вікна")]
for k,(key,t) in enumerate(left): U(key,4.0+(0.2 if k%2 else 0),1.25*k,t)
R=8.75
U("rerun",R,7.9,"Повторити команду\nз історії",2.65)
U("danger",R,6.6,"Попередити про\nнебезпечну команду",2.85)
U("hl",R,5.3,"Підсвітити\nсинтаксис",2.2)
U("save",R,3.75,"Зберегти\nв історію",2.2)
U("explain",R,2.3,"Пояснити\nпомилку (AI)",2.2)
actor(-1.3,5.0,"Користувач"); actor(12.0,4.6,"PowerShell\n(pwsh)"); actor(12.0,1.1,"Ollama (AI)")
for key,_ in left: assoc(key,-1.0,5.15)
assoc("run",11.7,4.75); assoc("explain",11.7,1.25); assoc("ai",11.7,1.15)
dep("run","hl","«include»",0,0.02); dep("run","save","«include»",0,0.0)
dep("danger","run","«extend»",-0.1,0.05); dep("explain","run","«extend»",0.1,-0.05)
dep("rerun","hist","«extend»",0,0.05)
fig.savefig("report/img/usecase.png",dpi=200,bbox_inches="tight",facecolor="white")
