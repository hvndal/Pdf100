import Foundation

/// Scripts the app runs in its own web view to measure a laid out page. Scripts inside people's files never run.
enum PrintScript {
    /// Shared helpers. Positions are in the page's own pixels, whatever `zoom` is set on the way.
    private static let helpers = #"""
    function width(zoom){var d=document.createElement('div');d.style.cssText='position:absolute;width:100px;height:1px;zoom:'+zoom;document.body.appendChild(d);var w=d.getBoundingClientRect().width;d.remove();return w;}
    var local=width(0.5)/width(1)>0.75,zooms=new Map();
    function zoomOf(e){if(!e||e.nodeType!==1)return 1;if(zooms.has(e))return zooms.get(e);var z=(parseFloat(getComputedStyle(e).zoom)||1)*zoomOf(e.parentElement);zooms.set(e,z);return z;}
    function box(r,e){var z=local?zoomOf(e):1;return{l:r.left*z+scrollX,t:r.top*z+scrollY,r:r.right*z+scrollX,b:r.bottom*z+scrollY,w:r.width*z,h:r.height*z};}
    function rect(e){return box(e.getBoundingClientRect(),e);}
    function texts(){return document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT,{acceptNode:function(n){return n.data.trim()&&!/^(SCRIPT|STYLE|NOSCRIPT|TITLE)$/.test(n.parentElement?n.parentElement.tagName:'')?1:3;}});}
    """#

    private static func call(_ body: String) -> String { "(function(){\n\(helpers)\n\(body)\n})()" }

    /// Gets a page ready for paper: opens scroll areas, sets the text size and shrinks tables wider than the paper.
    /// Returns JSON with the smallest scale used and the number of characters and pictures.
    static func prepare(width: Double, textPoints: Double?, opensScrollAreas: Bool, repeatsFirstRow: Bool) -> String {
        call(#"""
        var W=\#(width),size=\#(textPoints ?? 0),smallest=1;
        if(\#(opensScrollAreas)){
          Array.from(document.body.querySelectorAll('*')).forEach(function(e){
            if(e.ownerSVGElement)return;
            var s=getComputedStyle(e);
            if(s.position==='fixed'||s.position==='sticky'||s.position==='-webkit-sticky')e.style.setProperty('position','static','important');
            if((/auto|scroll/.test(s.overflowY)&&e.scrollHeight>e.clientHeight+2)||(/auto|scroll/.test(s.overflowX)&&e.scrollWidth>e.clientWidth+2)){
              e.style.setProperty('overflow','visible','important');e.style.setProperty('height','auto','important');e.style.setProperty('max-height','none','important');
            }
          });
        }
        Array.from(document.images).forEach(function(i){
          if(!i.complete||i.naturalWidth>0||/\.svg|image\/svg/i.test(i.src))return;
          if(i.alt){var s=document.createElement('span');s.textContent='['+i.alt+']';i.replaceWith(s);}else i.remove();
        });
        Array.from(document.querySelectorAll('table')).forEach(function(t){
          if(t.tHead||t.rows.length<2)return;
          var row=t.rows[0],cells=Array.from(row.cells),filled=cells.filter(function(c){return c.textContent.trim();});
          if(cells.some(function(c){return c.rowSpan>1;}))return;
          var all=cells.length&&cells.every(function(c){return c.tagName==='TH';});
          var numbers=filled.filter(function(c){return /^[-+(]?[$€£¥]?\s*[\d.,]+\s*%?\)?$/.test(c.textContent.trim());}).length;
          var bold=filled.filter(function(c){return parseInt(getComputedStyle(c.querySelector('b,strong,span,p')||c).fontWeight)>=600;}).length;
          var words=\#(repeatsFirstRow)&&t.rows.length>12&&filled.length>1&&(numbers===0||bold*2>filled.length);
          if(!all&&!words)return;
          var h=document.createElement('thead');h.appendChild(row);
          t.insertBefore(h,Array.from(t.children).find(function(c){return !/^(CAPTION|COLGROUP|COL)$/.test(c.tagName);})||null);
        });
        if(size>0){
          var w=texts(),count={},n,seen=0;
          while((n=w.nextNode())&&seen<6000){seen++;var f=Math.round(parseFloat(getComputedStyle(n.parentElement).fontSize)*2)/2;count[f]=(count[f]||0)+n.data.trim().length;}
          var usual=Object.keys(count).sort(function(a,b){return count[b]-count[a];})[0];
          if(usual>0){var z=Math.min(4,Math.max(0.4,size*4/3/usual));if(Math.abs(z-1)>0.02)document.body.style.zoom=z;}
        }
        for(var pass=0;pass<4;pass++){
          var changed=false;zooms.clear();
          Array.from(document.querySelectorAll('table')).forEach(function(t){
            var p=t.parentElement;if(!p||p.closest('table'))return;
            var r=rect(t),room=Math.min(W,rect(p).r-(parseFloat(getComputedStyle(p).paddingRight)||0))-Math.max(0,r.l);
            if(room<40||r.w<=room+1)return;
            var own=(parseFloat(getComputedStyle(t).zoom)||1)*room/r.w*0.998;
            t.style.zoom=own;smallest=Math.min(smallest,own);changed=true;
          });
          if(!changed)break;
        }
        var full=document.documentElement.scrollWidth;
        if(full>W+2){var k=Math.max(0.35,W/full);document.body.style.zoom=(parseFloat(getComputedStyle(document.body).zoom)||1)*k;smallest=Math.min(smallest,k);}
        return JSON.stringify({smallest:smallest,characters:(document.body.innerText||'').trim().length,pictures:document.querySelectorAll('img,svg,canvas,video,object,embed,iframe').length,title:document.title||''});
        """#)
    }

    /// Cuts the page into sheets `height` pixels tall without slicing through lines, pictures or table rows.
    /// Returns JSON: one list of strips per sheet, each strip as [top, height]. A table that continues starts with its header strip.
    static func plan(height: Double) -> String {
        call(#"""
        var H=\#(height),boxes=[],force=[],heads=[],end=0;
        var always=/^(page|always|left|right|recto|verso)$/;
        Array.from(document.body.querySelectorAll('*')).forEach(function(e){
          if(e.ownerSVGElement||!e.getClientRects().length)return;
          var s=getComputedStyle(e),r=rect(e),tag=e.tagName.toUpperCase();
          if(s.visibility==='hidden')return;
          if(always.test(s.breakBefore))force.push(r.t);
          if(always.test(s.breakAfter))force.push(r.b);
          if(/^avoid/.test(s.breakInside)||/^(IMG|SVG|VIDEO|CANVAS|TR|FIGURE)$/.test(tag)){if(r.h>0)boxes.push([r.t,r.b]);}
          if((/^H[1-6]$/.test(tag)||/^avoid/.test(s.breakAfter))&&r.h>0&&r.h<H/3)boxes.push([r.t,r.b+40]);
          if(!e.firstElementChild)end=Math.max(end,r.b);
          if(tag==='TABLE'&&e.tHead){
            var h=rect(e.tHead),first=Array.from(e.rows).find(function(x){return x.parentElement!==e.tHead;});
            if(h.h>0&&h.h<H/3)heads.push({t:h.t,b:h.b,end:r.b});
            if(first)boxes.push([h.t,rect(first).b]);
          }
        });
        var walker=texts(),node,range=document.createRange();
        while(node=walker.nextNode()){
          range.selectNodeContents(node);
          var parent=node.parentElement;if(parent.ownerSVGElement)continue;
          Array.from(range.getClientRects()).forEach(function(c){var r=box(c,parent);if(r.h>0&&r.w>0){boxes.push([r.t,r.b]);end=Math.max(end,r.b);}});
        }
        if(end<=0)end=rect(document.body).b;
        end=Math.ceil(end);
        boxes=boxes.filter(function(b){return b[1]-b[0]<=H;}).sort(function(a,b){return a[0]-b[0];});
        force.sort(function(a,b){return a-b;});
        function firstFrom(y){var lo=0,hi=boxes.length;while(lo<hi){var m=(lo+hi)>>1;if(boxes[m][0]<y)lo=m+1;else hi=m;}return lo;}
        var pages=[],y=0;
        while(y<end-1&&pages.length<20000){
          var strips=[],room=H;
          var head=heads.find(function(h){return y>h.b-1&&y<h.end-2;});
          if(head){var top=Math.floor(head.t),tall=Math.ceil(head.b)-top;strips.push([top,tall]);room-=tall;}
          var limit=Math.floor(y+room),stop=limit,must=force.find(function(f){return f>y+1&&f<=limit;});
          if(must!==undefined)stop=Math.round(must);
          else if(end<=limit)stop=end;
          else{
            for(var again=true;again;){
              again=false;
              for(var i=firstFrom(stop-H);i<boxes.length&&boxes[i][0]<stop;i++)if(boxes[i][1]>stop+0.5){stop=Math.floor(boxes[i][0]);again=true;break;}
            }
            if(stop<=y+8)stop=limit;
          }
          strips.push([y,Math.max(1,stop-y)]);
          pages.push(strips);y=stop;
        }
        return JSON.stringify(pages);
        """#)
    }

    /// Finds the slides on a page that holds a presentation: many boxes of one size, one after the other.
    /// `shape` is width divided by height if known. Returns JSON: [left, top, width, height] each, or an empty list.
    static func slides(shape: Double?) -> String {
        call(#"""
        var best=[],known=\#(shape ?? 0);
        [document.body].concat(Array.from(document.body.querySelectorAll('*'))).forEach(function(p){
          if(p.ownerSVGElement)return;
          var groups={};
          Array.from(p.children).forEach(function(c){
            var r=rect(c),shape=r.w/r.h;
            if(known>0?Math.abs(shape/known-1)>0.02||r.w<40:r.w<300||r.h<200||shape<1.2||shape>2)return;
            var k=Math.round(r.w/2)+'x'+Math.round(r.h/2);(groups[k]=groups[k]||[]).push([r.l,r.t,r.w,r.h]);
          });
          Object.keys(groups).forEach(function(k){if(groups[k].length>best.length)best=groups[k];});
        });
        best.sort(function(a,b){return a[1]-b[1]||a[0]-b[0];});
        var last=best[best.length-1],bottom=rect(document.body).b;
        if(!last||bottom>last[1]+last[3]*1.6)best=[];
        return JSON.stringify(best);
        """#)
    }

    /// The system's viewer draws old Word files as sheets of their own, with the margins inside. This makes a sheet as wide as the paper, `width`,
    /// and takes the space above the first line and below the last one away, because every printed page gets its own.
    /// Returns JSON with the width of a sheet and the height of the space above the first line, as a share of that width. Both are 0 if there are no sheets.
    static func fillPaper(width: Double) -> String {
        call(#"""
        var b=document.body,own=0,inside=0,all=b.textContent.trim().length,meta=document.querySelector('meta[name=viewport]');
        var first=texts().nextNode(),top=Infinity;
        if(first){var g=document.createRange();g.selectNodeContents(first);var c=g.getClientRects()[0];if(c)top=box(c,first.parentElement).t;}
        if(document.images.length)top=Math.min(top,rect(document.images[0]).t);
        // In a narrow page, only sheets keep their width.
        b.style.setProperty('width','200px','important');
        Array.from(b.children).forEach(function(e){
          var s=getComputedStyle(e),w=rect(e).w+(parseFloat(s.marginLeft)||0)+(parseFloat(s.marginRight)||0);
          if(s.position==='absolute'||s.display==='none'||/^(TABLE|IMG)$/.test(e.tagName)||w<300)return;
          own=Math.max(own,w);inside+=e.textContent.trim().length;
        });
        b.style.removeProperty('width');
        if(inside*2<all)own=0;
        // Or the page itself has the width of a sheet.
        var named=meta?parseFloat((/(?:^|[,;\s])width\s*=\s*([\d.]+)/.exec(meta.content)||[])[1]):0;
        if(!own&&named>=300&&Math.abs(named-document.documentElement.clientWidth)<3)own=named;
        if(!own)return JSON.stringify({width:0,top:0});
        function strip(e,side){
          for(;e&&!/^(TABLE|IMG)$/.test(e.tagName)&&!e.ownerSVGElement;e=side==='top'?e.firstElementChild:e.lastElementChild){
            e.style.setProperty('margin-'+side,'0','important');e.style.setProperty('padding-'+side,'0','important');
            e.style.setProperty('min-height','0','important');
            if(side==='bottom')e.style.setProperty('break-after','auto','important');
          }
        }
        // Sheets as tall as a page each start on a new one.
        Array.from(b.children).forEach(function(e,i){
          if(i===0||!(parseFloat(getComputedStyle(e).minHeight)>=300))return;
          e.style.setProperty('min-height','0','important');e.style.setProperty('break-before','page','important');
          strip(e,'top');strip(e,'bottom');
        });
        b.style.setProperty('margin','0','important');
        strip(b,'top');strip(b,'bottom');
        b.style.zoom=\#(width)/own;
        return JSON.stringify({width:own,top:isFinite(top)?Math.max(0,top)/own:0});
        """#)
    }

    /// Asks the page for pictures it would only load on scrolling.
    static let loadEverything = "(function(){document.querySelectorAll('img[loading=lazy],iframe[loading=lazy]').forEach(function(i){i.loading='eager';});return 'ok';})()"
    /// "yes" once pictures and fonts are there.
    static let isSettled = "(function(){var waiting=Array.from(document.images).some(function(i){return !i.complete;});return !waiting&&(!document.fonts||document.fonts.status==='loaded')?'yes':'no';})()"
}
