(() => {

const canvas = document.getElementById("brain");

const ctx = canvas.getContext("2d");

const reduced = window.matchMedia(
  "(prefers-reduced-motion: reduce)"
).matches;

let width = 0;
let height = 0;

let nodes = [];
let edges = [];
let pulses = [];

let frame = null;

let mouseX = 0;
let mouseY = 0;

let targetX = 0;
let targetY = 0;

function random(min,max){
  return min + Math.random() * (max-min);
}

function insideBrain(x,y){

  const shapes = [
    [-.31,-.42,.39,.37],
    [.31,-.42,.39,.37],

    [-.57,-.15,.35,.42],
    [.57,-.15,.35,.42],

    [-.27,-.04,.41,.62],
    [.27,-.04,.41,.62],

    [-.55,.27,.33,.34],
    [.55,.27,.33,.34],

    [-.24,.43,.36,.30],
    [.24,.43,.36,.30]
  ];

  const inside = shapes.some(s => {

    const a = (x-s[0])/s[2];
    const b = (y-s[1])/s[3];

    return a*a + b*b < 1;

  });

  const middle =
    Math.abs(x + Math.sin(y*14)*.014)
    < .032 && y < .52;

  return inside && !middle;
}

function generate(){

  const rect = canvas.getBoundingClientRect();

  if(!rect.width || !rect.height)return;

  width = rect.width;
  height = rect.height;

  const dpr = Math.min(
    window.devicePixelRatio || 1,
    2
  );

  canvas.width = width*dpr;
  canvas.height = height*dpr;

  ctx.setTransform(dpr,0,0,dpr,0,0);

  nodes = [];
  edges = [];
  pulses = [];

  const count =
    window.innerWidth < 700 ? 290 : 470;

  while(nodes.length < count){

    const x = random(-1,1);
    const y = random(-.85,.8);

    if(!insideBrain(x,y))continue;

    nodes.push({
      x,
      y,
      z:random(-.55,.55),
      phase:random(0,Math.PI*2),
      radius:random(.5,1.7),
      opacity:random(.4,1)
    });

  }

  for(let i=0;i<nodes.length;i++){

    const nearest = [];

    for(let j=i+1;j<nodes.length;j++){

      const dx = nodes[i].x - nodes[j].x;
      const dy = nodes[i].y - nodes[j].y;

      const distance = Math.hypot(dx,dy);

      if(distance < .175){

        nearest.push({
          index:j,
          distance
        });

      }

    }

    nearest.sort((a,b)=>
      a.distance-b.distance
    );

    nearest.slice(0,4).forEach(item=>{

      edges.push({
        a:i,
        b:item.index,
        phase:random(0,6.28),
        opacity:random(.15,.55)
      });

    });

  }

  for(let i=0;i<25;i++){

    pulses.push({
      edge:Math.floor(
        Math.random()*edges.length
      ),
      progress:Math.random(),
      speed:random(.002,.008)
    });

  }

}

function draw(time){

  if(
    document.hidden ||
    document.body.classList.contains("chat-mode")
  ){

    frame = null;
    return;

  }

  const t = reduced ? 0 : time*.001;

  ctx.clearRect(0,0,width,height);

  mouseX += (targetX-mouseX)*.04;
  mouseY += (targetY-mouseY)*.04;

  const scaleX = Math.min(
    width*.42,
    height*.65
  );

  const scaleY = height*.55;

  const positions = nodes.map(n=>({

    x:
      width*.5 +
      n.x*scaleX +
      mouseX*n.z*21 +
      Math.sin(t*.55+n.phase)*1.3,

    y:
      height*.51 +
      n.y*scaleY +
      mouseY*n.z*13 +
      Math.cos(t*.63+n.phase)*1.3

  }));

  edges.forEach(edge=>{

    const a = positions[edge.a];
    const b = positions[edge.b];

    const opacity = edge.opacity *
      (.76+.24*Math.sin(t+edge.phase));

    ctx.beginPath();

    ctx.moveTo(a.x,a.y);
    ctx.lineTo(b.x,b.y);

    ctx.lineWidth = .8;

    ctx.strokeStyle =
      `rgba(218,35,75,${opacity})`;

    ctx.stroke();

  });

  nodes.forEach((node,index)=>{

    const p = positions[index];

    const opacity = node.opacity *
      (.75+.25*Math.sin(t*1.5+node.phase));

    ctx.beginPath();

    ctx.arc(
      p.x,p.y,node.radius,0,Math.PI*2
    );

    ctx.fillStyle =
      `rgba(255,99,137,${opacity})`;

    ctx.fill();

    if(node.radius > 1.45){

      ctx.beginPath();

      ctx.arc(p.x,p.y,4,0,Math.PI*2);

      ctx.fillStyle =
        `rgba(255,35,85,${opacity*.13})`;

      ctx.fill();

    }

  });

  pulses.forEach(pulse=>{

    const edge = edges[pulse.edge];

    if(!edge)return;

    const a = positions[edge.a];
    const b = positions[edge.b];

    const x = a.x +
      (b.x-a.x)*pulse.progress;

    const y = a.y +
      (b.y-a.y)*pulse.progress;

    ctx.beginPath();

    ctx.arc(x,y,1.8,0,Math.PI*2);

    ctx.fillStyle = "#ffd4de";
    ctx.shadowColor = "#ff174d";
    ctx.shadowBlur = 10;

    ctx.fill();

    ctx.shadowBlur = 0;

    if(!reduced){

      pulse.progress += pulse.speed;

      if(pulse.progress > 1){

        pulse.progress = 0;

        pulse.edge = Math.floor(
          Math.random()*edges.length
        );

      }

    }

  });

  if(!reduced){
    frame = requestAnimationFrame(draw);
  }

}

function start(){

  if(frame)cancelAnimationFrame(frame);

  frame = null;

  generate();

  draw(performance.now());

}

window.addEventListener("pointermove",e=>{

  if(reduced)return;

  targetX =
    (e.clientX/window.innerWidth-.5)*2;

  targetY =
    (e.clientY/window.innerHeight-.5)*2;

},{passive:true});

let resizeTimer;

window.addEventListener("resize",()=>{

  clearTimeout(resizeTimer);

  resizeTimer = setTimeout(start,180);

});

document.addEventListener(
  "visibilitychange",
  ()=>{

    if(!document.hidden)start();

  }
);

const observer = new MutationObserver(()=>{

  if(!document.body.classList.contains("chat-mode")){
    start();
  }

});

observer.observe(document.body,{
  attributes:true,
  attributeFilter:["class"]
});

start();

})();
