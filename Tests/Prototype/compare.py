"""Exercise the standalone sample in a disposable offline browser profile."""
import os
import subprocess
import tempfile
from pathlib import Path

page = Path(__file__).resolve().parents[2] / 'Previews/Rhythm-Compare.html'
chrome = os.environ.get('CHROME', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
test = """<script>
try {
 const expect=(v,label)=>{if(!v)throw Error(label)}
 audioBtn.click()
 expect(!sound,'mute')
 for(const [index,button] of scenarios.entries()){
  button.click()
  expect(board.children.length===(compare?3:1) && board.querySelector('.B'),'variants')
  expect(document.documentElement.scrollWidth<=innerWidth,'overflow')
  for(const section of board.children){
   const find=s=>section.querySelector(s), rows=()=>[...section.querySelectorAll('.task')]
   const n=index===1?8:4
   expect(rows().length===n && section.querySelectorAll('.done').length===0,'independent sample')
   find('.edit').click()
   find('.edit').dispatchEvent(new PointerEvent('pointerdown',{bubbles:true}))
   find('.name').click()
   expect(!find('.done'),'drag from title')
   find('.edit').focus()
   find('.edit').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',isComposing:true}))
   expect(document.activeElement===find('.edit'),'IME enter')
   const blankPress=new PointerEvent('pointerdown',{bubbles:true,cancelable:true})
   find('.name').dispatchEvent(blankPress)
   expect(blankPress.defaultPrevented && document.activeElement!==find('.edit'),'no caret on whitespace')
   expect(!find('.done'),'title is editable')
   find('.name').click()
   expect(find('.task').classList.contains('done'),'blank after title')
   find('.task').click()
   expect(!find('.done'),'blank toggles off')
   find('.meta').click()
   expect(find('.done'),'empty timestamp')
   find('.check').click()
   expect(!find('.done'),'checkbox toggles once')
   if(section.classList.contains('B') && index===2){
    const style=getComputedStyle(find('.name'))
    expect(parseFloat(style.paddingTop)>=8 && parseFloat(style.lineHeight)>=23,'wrapped spacing')
    expect(find('.task').offsetHeight>=66,'long title')
   }
   const positions=rows().map(r=>r.querySelector('.check').getBoundingClientRect().top)
   const widths=rows().map(r=>r.querySelector('.name').clientWidth)
   rows().forEach((r,j)=>{
    r.querySelector('.check').click()
    expect(r.querySelector('.name').clientWidth===widths[j],'title reflow')
    if(section.classList.contains('B')){
     expect(+section.dataset.stage===(n===4?[0,1,2,3]:[0,0,0,1,1,2,2,3])[j],'stage')
    }
   })
   expect(find('.score').textContent.includes('全部完成'),'completed')
   if(section.classList.contains('B') && !reduced.matches)
    expect(section.getAnimations({subtree:true}).filter(a=>a.id==='finish').length>=n*2,'closing wave')
   rows().forEach((row,i)=>{
    expect(Math.abs(row.querySelector('.check').getBoundingClientRect().top-positions[i])<1,'movement '+section.className)
    expect(row.scrollWidth<=row.clientWidth+1,'row overflow')
   })
   if(section.classList.contains('B')&&!reduced.matches){
    expect(section.querySelectorAll('.finale i').length===36,'confetti')
    expect(getComputedStyle(find('.finale')).pointerEvents==='none','no blocked clicks')
   }else expect(!find('.finale'),'no finale')
   find('.time').click()
   expect(picker.open,'dialog')
   picker.querySelector('input').value='08:20'
   picker.close('ok');picker.onclose()
   expect(find('.time').textContent==='08:20','time')
   find('.check').click()
   expect(find('.time').hidden && !find('.finale'),'undo completion')
   expect(!section.getAnimations({subtree:true}).some(a=>a.id==='finish'),'cancel closing wave')
   const name=find('.edit').textContent
   find('.type svg').dispatchEvent(new MouseEvent('click',{bubbles:true}))
   expect(section.querySelectorAll('.done').length===n-1,'type only')
   expect(rows().at(-1).querySelector('.edit').textContent===name,'move')
   find('.remove').click();expect(rows().length===n-1,'delete')
   expect(!find('.undo')&&!section.textContent.includes('已删除任务'),'silent delete')
   const undoKey=()=>new KeyboardEvent('keydown',{key:'z',metaKey:true,bubbles:true,cancelable:true})
   find('input').dispatchEvent(undoKey())
   expect(rows().length===n-1,'preserve text undo')
   document.body.dispatchEvent(undoKey())
   expect(rows().length===n,'restore')
   find('input').value='  ';find('form').requestSubmit()
   expect(rows().length===n,'ignore empty')
   const draft=find('input')
   draft.focus();draft.value='测试';draft.setSelectionRange(1,1)
   const tab=(opts={})=>draft.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',cancelable:true,...opts}))
   expect(tab({shiftKey:true}) && tab({isComposing:true}),'navigation and IME')
   expect(!tab() && find('.Sup[aria-pressed=true]'),'Tab to Sup')
   expect(document.activeElement===draft && draft.selectionStart===1 && draft.value==='测试','keep caret')
   expect(!tab() && find('.kinds button').getAttribute('aria-pressed')==='true','Tab back')
   find('.kinds .Sup').click()
   find('input').value='测试';find('form').requestSubmit()
   expect(rows().length===n+1 && rows().at(-1).querySelector('.type.Sup'),'add Sup')
   find('.kinds button').click()
   find('input').value='新核心任务';find('form').requestSubmit()
   expect(rows().find(r=>r.querySelector('.edit').textContent==='新核心任务').querySelector('.type.Core'),'add Core')
  }
  document.querySelector('#resetBtn').click()
  expect(board.querySelectorAll('.done').length===0,'reset')
 }
  document.title='TEST-PASS'
} catch(err) { document.title='FAILED '+err }
</script>"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder)/'test.html'
    path.write_text(page.read_text().replace('</html>',test+'</html>'))
    for suffix in ("", "#compare"):
        result = subprocess.run([chrome,'--headless','--disable-background-networking','--no-first-run',
            '--disable-extensions','--user-data-dir='+folder+'/profile', '--window-size='+os.getenv('SIZE','1440,900'),'--dump-dom',path.as_uri()+suffix],
            capture_output=True,text=True,timeout=18,check=True)
        title = result.stdout.split('<title>')[1].split('</title>')[0]
        print(title)
        assert title=='TEST-PASS'
