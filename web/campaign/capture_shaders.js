// Runs only in the publisher's Chrome test. Record the exact programs Godot linked for this scene.
(() => {
  const proto=WebGL2RenderingContext.prototype;
  const types=new WeakMap(), sources=new WeakMap(), attached=new WeakMap(), bindings=new WeakMap();
  const create=proto.createShader, source=proto.shaderSource, attach=proto.attachShader;
  const bind=proto.bindAttribLocation, link=proto.linkProgram;
  const seen=new Map(), lineIds=new Map(), lines=[], stages=[], programs=[];
  proto.createShader=function(type){
    const shader=create.call(this,type);
    if(shader)types.set(shader,type);
    return shader;
  };
  proto.shaderSource=function(shader,text){
    sources.set(shader,text);
    return source.call(this,shader,text);
  };
  proto.attachShader=function(program,shader){
    if(!attached.has(program))attached.set(program,[]);
    attached.get(program).push(shader);
    return attach.call(this,program,shader);
  };
  proto.bindAttribLocation=function(program,index,name){
    if(!bindings.has(program))bindings.set(program,[]);
    bindings.get(program).push([index,name]);
    return bind.call(this,program,index,name);
  };
  function stage(shader){
    const text=sources.get(shader);
    if(seen.has(text))return seen.get(text);
    const id=stages.length;
    const ids=text.split("\n").map(line=>{
      if(!lineIds.has(line)){lineIds.set(line,lines.length);lines.push(line);}
      return lineIds.get(line);
    });
    stages.push([types.get(shader),ids]);
    seen.set(text,id);
    return id;
  }
  proto.linkProgram=function(program){
    if(document.documentElement.dataset.scene===__SCENE__){
      const pair=attached.get(program)||[];
      if(pair.length===2)programs.push([pair.map(stage),bindings.get(program)||[]]);
    }
    return link.call(this,program);
  };
  window.campaignShaderProfile={lines,stages,programs};
})();
