// Prepare only the destinations advertised by the campaign. Godot owns the detached nodes.
let routeEpoch=0, routeBytes=0, decoder=null, pendingJob=null, finishJob=null;
const routePlans=new Map(), routeFiles=new Map(), decodeQueue=[];
let preparing=false, roomSizes=null, paintSizes=null;
const commonRoadArt=new Set();
const enemyOwners=new Map();
window.enemyPageMiss=path=>{
  window.enemyPageMisses=(window.enemyPageMisses||0)+1;
  window.lastEnemyPageMiss=path;
};
window.keepEnemyPage=path=>enemyOwners.has(path);
function keepEnemyRooms(rooms){
  for(const [path,owners] of enemyOwners){
    for(const room of owners)if(!rooms.includes(room))owners.delete(room);
    if(!owners.size)enemyOwners.delete(path);
  }
}
let enemyPageSizes=null;
const hearthPictures=new Map();
window.noteHearthPicture=(path,mipmaps)=>{
  const file=path.replace(/^\/campaign\//,"");
  if(manifest.files[file])hearthPictures.set(file,mipmaps);
};
let stagingFiles=false;
const roomTextureLimit=192*1024*1024;
window.hasRoomJob=false;
window.takeRoomJob=()=>{
  stagingFiles=!!pendingJob;
  return pendingJob;
};
window.finishRoomJob=()=>{
  const done=finishJob;
  stagingFiles=false;
  pendingJob=null;finishJob=null;window.hasRoomJob=false;
  if(done)done();
};
function stopRoomJobs(){
  routeEpoch++;
  decodeQueue.length=0;
  routePlans.clear();
  routeBytes=0;
  window.finishRoomJob();
}
function stageJob(job,token){
  if(token!==routeEpoch)return Promise.resolve();
  return new Promise(resolve=>{
    pendingJob=job;finishJob=resolve;window.hasRoomJob=true;
  });
}
async function fileBytes(path){
  const entry=manifest.files[path];
  const data=await fetchPack(entry[0],false);
  return data.subarray(entry[1],entry[1]+entry[2]);
}
async function pinFile(path,token){
  if(!manifest.files[path])return null;
  const bytes=await fileBytes(path);
  if(token===routeEpoch)routeFiles.set(path,bytes.slice());
  return bytes;
}
function textureWorker(){
  self.onmessage=async({data})=>{
    let frame,image,bitmap;
    try {
      let pixels,width,height;
      try {if(typeof ImageDecoder!=="undefined" && await ImageDecoder.isTypeSupported(data.type)){
        image=new ImageDecoder({data:data.bytes,type:data.type,colorSpaceConversion:"none",
          ...(data.width?{desiredWidth:data.width,desiredHeight:data.height}:{})});
        frame=(await image.decode()).image;
        width=frame.codedWidth;height=frame.codedHeight;
        const options={format:"RGBA"};
        pixels=new Uint8Array(frame.allocationSize(options));
        await frame.copyTo(pixels,options);
      }}catch{pixels=null;}
      if(!pixels){
        bitmap=await createImageBitmap(new Blob([data.bytes],{type:data.type}),data.width?
          {resizeWidth:data.width,resizeHeight:data.height,resizeQuality:"high"}:{});
        width=bitmap.width;height=bitmap.height;
        const ctx=new OffscreenCanvas(width,height).getContext("2d",{willReadFrequently:true});
        ctx.drawImage(bitmap,0,0);
        pixels=ctx.getImageData(0,0,width,height).data;
      }
      if(data.redOnly){
        const red=new Uint8Array(width*height);
        for(let i=0;i<red.length;i++)red[i]=pixels[i*4];
        pixels=red;
      }
      self.postMessage({width,height,pixels:pixels.buffer},[pixels.buffer]);
    }catch(error){self.postMessage({error:String(error)});}
    finally{frame?.close();image?.close();bitmap?.close();}
  };
}
async function decodeFile({path,width,height,redOnly}){
  if(!decoder){
    const url=URL.createObjectURL(new Blob(["("+textureWorker.toString()+")()"],{type:"text/javascript"}));
    try{decoder=new Worker(url);}finally{URL.revokeObjectURL(url);}
  }
  const bytes=(await fileBytes(path)).slice();
  const webp=bytes[0]===82 && bytes[8]===87;
  return await new Promise((resolve,reject)=>{
    decoder.onmessage=({data})=>data.error?reject(Error(data.error)):resolve(data);
    decoder.onerror=event=>{decoder.terminate();decoder=null;reject(Error(event.message));};
    decoder.postMessage({bytes,type:webp?"image/webp":"image/png",width,height,redOnly},[bytes.buffer]);
  });
}
function roomTextures(map){
  const layers=map.layers, names=new Set();
  if(layers.backdrop) names.add("backdrop.png");
  else{
    for(const f of ["sky.png","far.png","mid_a.png","mid_b.png"])names.add(f);
    if(map.look?.hills)names.add("hills.png");
  }
  for(const key of ["back_far","back","play"]){
    const layer=layers[key];
    if(layer)for(const piece of layer.pieces||[layer]){
      names.add(piece.file);if(key==="play")names.add(piece.sway);
    }
  }
  for(const key of ["water","thorns","brambles","props"])
    for(const prop of map[key]||[])names.add(prop.file);
  return [...names].filter(Boolean);
}
async function* planRoom(room,token){
  if(room==="hearth"){
    for(const path of manifest.assetPlan.hearth.models){
      await pinFile(path,token);
      yield {type:"model",room,file:"/campaign/"+path};
    }
    let retained=0;
    paintSizes??=JSON.parse(manifest.bootstrap["greybox/web_paint_sizes.json"]);
    for(const [path,mipmaps] of hearthPictures){
      const size=paintSizes[path];
      if(!size)continue;
      const bytes=size[0]*size[1]*(mipmaps?16/3:4);
      if(retained+bytes>128*1024*1024)continue;
      retained+=bytes;
      yield {type:"court",room,file:"/campaign/"+path,path,mipmaps};
    }
    return;
  }
  const dir="levels/rooms/"+room+"/build/", level="greybox/levels/"+room+".txt";
  if(!manifest.files[level])return false;
  const [,raw]=await Promise.all([pinFile(level,token),pinFile(dir+"manifest.json",token),pinFile(dir+"map.txt",token)]);
  const map=raw?JSON.parse(new TextDecoder().decode(raw)):null;
  const painted=Boolean(map && (manifest.files[dir+"sky.png"] || manifest.files[dir+"backdrop.png"]));
  yield {type:"geometry",room,painted,labels:!/(^|_)(summer|autumn|winter)(_|$)/.test(room)};
  const music=manifest.assetPlan.rooms[room].music;
  const track=music.split("/").pop().replace(/\.ogg$/,"");
  if(window.preparedTrack!==track && manifest.files[music]){
    await pinFile(music,token);
    yield {type:"music",room,track,file:"/campaign/"+music};
  }
  const wheel=manifest.assetPlan.wheel;
  if(!window.roadWheelReady && manifest.files[wheel]){
    await pinFile(wheel,token);
    yield {type:"wheel",room};
  }
  for(const path of ["ui/art/box.png","ui/art/tab.png","ui/art/ring.png","ui/art/pip-flame.png",
    ...["chest-1","chest-2","chest-3","cinder","coin","small-heart","oatcake"].map(n=>"art/pickups/"+n+".png")]){
    if(!commonRoadArt.has(path) && manifest.files["greybox/"+path]){
      yield {type:"common",room,file:"res://"+path,path:"greybox/"+path};
      if(token===routeEpoch)commonRoadArt.add(path);
    }
  }
  if(painted){
    roomSizes??=JSON.parse(manifest.bootstrap["greybox/web_room_sizes.json"]);
    paintSizes??=JSON.parse(manifest.bootstrap["greybox/web_paint_sizes.json"]);
    const jobs=[];
    let bytes=0,nearBytes=0;
    const play=map.layers.play;
    const nearFiles=new Set(play?(play.pieces||[play]).map(piece=>piece.file):[]);
    for(const file of roomTextures(map)){
      const compact=dir+(map.compact_textures?.[file]||"");
      const path=paintSizes[compact]?compact:dir+file;
      if(!manifest.files[path])continue; // The renderer also skips absent parallax strips.
      const [w,h]=paintSizes[path], [logicalW,logicalH]=roomSizes[path]||[w,h];
      const redOnly=file.includes("sway");
      const scale=Math.min(1,4096/Math.max(w,h));
      const width=Math.max(1,Math.round(w*scale)),height=Math.max(1,Math.round(h*scale));
      const size=width*height*(redOnly?1:4);
      bytes+=size;
      if(nearFiles.has(file))nearBytes+=size;
      jobs.push({type:"paint",room,file,path,logicalW,logicalH,width,height,redOnly});
    }
    const scale=Math.min(1,Math.sqrt(roomTextureLimit/bytes));
    // In the fidelity trial reserve detail for the painted surface beneath the actors.
    let nearScale=scale,farScale=scale;
    if(build.prioritizeForeground && bytes>roomTextureLimit && nearBytes && bytes>nearBytes){
      const nearBudget=Math.min(nearBytes,Math.max(nearBytes*scale*scale,roomTextureLimit*.72));
      nearScale=Math.sqrt(nearBudget/nearBytes);
      farScale=Math.min(1,Math.sqrt((roomTextureLimit-nearBudget)/(bytes-nearBytes)));
    }
    for(const job of jobs){
      const layerScale=nearFiles.has(job.file)?nearScale:farScale;
      job.width=Math.max(1,Math.floor(job.width*layerScale));
      job.height=Math.max(1,Math.floor(job.height*layerScale));
      yield job;
    }
    yield {type:"assemble",room};
  }
  return yield* planActors(room,token);
}
async function* planActors(room,token){
  const plan=window.inspectCampaignAssets(room);
  enemyPageSizes??=JSON.parse(manifest.bootstrap["greybox/web_enemy_pages.json"]);
  if(plan.room.rival){
    const poses=JSON.parse(manifest.bootstrap["greybox/web_poses.json"])["art/rival"];
    for(const file of new Set(Object.values(poses).map(row=>row[0]))){
      if(!enemyOwners.has(file)){
        yield {type:"rival",room,file,path:file.replace("res://","greybox/")};
        if(token!==routeEpoch)return false;
        enemyOwners.set(file,new Set());
      }
      enemyOwners.get(file).add(room);
    }
  }
  const pages=new Set();
  for(const base of plan.sets){
    for(const file of manifest.assetPlan.pages[base])pages.add(file);
  }
  for(const file of pages){
    if(!enemyOwners.has(file)){
      const [width,height]=enemyPageSizes[file];
      yield {type:"enemy",room,file,path:file.replace("res://","greybox/"),width,height};
      if(token!==routeEpoch)return false;
      enemyOwners.set(file,new Set());
    }
    enemyOwners.get(file).add(room);
  }
  return true;
}
async function runPlans(){
  if(preparing)return;
  preparing=true;
  try{
    while(decodeQueue.length){
      const picked=selection?decodeQueue.findIndex(p=>p.room===selection.group):-1;
      const plan=decodeQueue.splice(Math.max(0,picked),1)[0], token=plan.token;
      if(token!==routeEpoch)continue;
      try{
        const {value:job,done}=await plan.tasks.next();
        if(token!==routeEpoch)continue;
        if(done && job!==false && plan.version!==kitVersion && manifest.assetPlan.rooms[plan.room]){
          plan.version=kitVersion;plan.tasks=planActors(plan.room,token);decodeQueue.push(plan);continue;
        }
        if(done){plan.ready=job!==false;if(!plan.ready)plan.error=Error("Destination unavailable: "+plan.room);continue;}
        if(job.path){
          let data;
          if(job.type==="enemy"){
            const bytes=await fileBytes(job.path);
            const stream=new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate"));
            data={pixels:await new Response(stream).arrayBuffer()};
          }else data=await decodeFile(job);
          if(token!==routeEpoch)continue;
          Object.assign(job,data);
          if(job.type==="paint")routeBytes+=data.pixels.byteLength;
        }
        await stageJob(job,token);
        if(job.type==="assemble")plan.assembled=true;
        if(token===routeEpoch)decodeQueue.push(plan);
      }catch(error){plan.error=error;console.warn("Could not prepare "+plan.room+" ahead of entry",error);}
    }
  }finally{preparing=false;}
}
function prepareRoomAhead(room){
  if(routePlans.has(room))return;
  const plan={room,token:routeEpoch,version:kitVersion,ready:false,tasks:planRoom(room,routeEpoch)};
  routePlans.set(room,plan);decodeQueue.push(plan);runPlans();
}
