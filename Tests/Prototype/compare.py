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
  expect(board.children.length===3,'variants')
  expect(document.documentElement.scrollWidth<=innerWidth,'overflow')
  for(const section of board.children){
   const find=s=>section.querySelector(s), rows=()=>[...section.querySelectorAll('.task')]
   const n=index===1?8:4
   expect(rows().length===n && section.querySelectorAll('.done').length===2,'independent sample')
   const positions=rows().map(r=>r.querySelector('.check').getBoundingClientRect().top)
   for(const box of section.querySelectorAll('.task:not(.done) .check'))box.click()
   expect(find('.score').textContent.includes('全部完成'),'completed')
   rows().forEach((row,i)=>{
    expect(Math.abs(row.querySelector('.check').getBoundingClientRect().top-positions[i])<1,'movement '+section.className)
    expect(row.scrollWidth<=row.clientWidth+1,'row overflow')
   })
   find('.time').click()
   expect(picker.open,'dialog')
   picker.querySelector('input').value='08:20'
   picker.close('ok');picker.onclose()
   expect(find('.time').textContent==='08:20','time')
   find('.check').click()
   expect(find('.time').hidden,'undo completion')
   const name=find('textarea').value
   find('.type').click()
   expect(rows().at(-1).querySelector('textarea').value===name,'move')
   find('.remove').click();expect(rows().length===n-1,'delete')
   find('.undo button').click();expect(rows().length===n,'restore')
   find('input').value='  ';find('form').requestSubmit()
   expect(rows().length===n,'ignore empty')
   find('input').value='测试';find('form').requestSubmit()
   expect(rows().length===n+1,'add')
  }
  document.querySelector('#resetBtn').click()
  expect(board.querySelectorAll('.done').length===6,'reset')
 }
  document.title='TEST-PASS'
} catch(err) { document.title='FAILED '+err }
</script>"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder)/'test.html'
    path.write_text(page.read_text().replace('</html>',test+'</html>'))
    result = subprocess.run([chrome,'--headless','--disable-background-networking','--no-first-run',
        '--disable-extensions','--user-data-dir='+folder+'/profile', '--window-size='+os.getenv('SIZE','1440,900'),'--dump-dom',path.as_uri()],
        capture_output=True,text=True,timeout=18,check=True)
    title = result.stdout.split('<title>')[1].split('</title>')[0]
    print(title)
    assert title=='TEST-PASS'
