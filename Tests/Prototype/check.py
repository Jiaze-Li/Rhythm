"""Exercise the standalone sample in a disposable offline browser profile."""
import os
import subprocess
import tempfile
from pathlib import Path

page = Path(__file__).resolve().parents[2] / 'Previews/Rhythm-Cards.html'
chrome = os.environ.get('CHROME', '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome')
test = """<script>
try {
  const expect = (ok, name) => { if (!ok) throw Error(name) }
  const rows = () => [...document.querySelectorAll('#list .task')]
  const click = (i, selector) => rows()[i].querySelector(selector).click()
  const enter = input => input.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter'}))
  const sorted = () => expect(!data().tasks.map(t=>t[2]).join('').includes('SupCore'), 'Core first')
  const count = rows().length
  $('add').click()
  $('note').focus()
  expect(rows().length === count && data().tasks.length === count, 'empty task left over')
  sorted()
  const draft = $('draft')
  draft.focus(); draft.value = '   '; enter(draft)
  expect(data().tasks.length === count, 'whitespace task')
  draft.value = '新任务'; enter(draft)
  expect(data().tasks.length === count+1 && !draft.value, 'add task')
  sorted()
  let i = data().tasks.findIndex(t => t[0]==='新任务')
  click(i,'.tag'); sorted()
  expect(data().tasks.at(-1)[2]==='Sup' && data().tasks.at(-1)[0]==='新任务', 'direct toggle')
  click(count,'.check')
  expect(data().tasks.at(-1)[1].length===5,'time')
  click(count,'.time'); $('body').querySelector('input').value='12:50'; $('body').querySelector('button').click()
  expect(data().tasks.at(-1)[1]==='12:50','edit time')
  click(count,'.remove');expect(rows().length===count,'delete')
  $('undo').click();expect(data().tasks.at(-1)[1]==='12:50','restore')
  click(count,'.check');expect(!data().tasks.at(-1)[1],'uncheck')
  for(let j=0;j<rows().length;j++) if(!data().tasks[j][1])click(j,'.check')
  expect($('progress').textContent.includes('全部完成'),'all done')
  draft.focus();draft.value='失焦保存';$('note').focus()
  expect(data().tasks.some(t=>t[0]==='失焦保存'),'blur')
  $('days').children[1].click();expect(!data().tasks.length,'date')
  $('today').click(); sorted()
  expect(data().tasks.length===count+2,'restore day')
  document.title='TEST-PASS'
} catch(err) { document.title='FAILED '+err }
</script>"""
with tempfile.TemporaryDirectory() as folder:
    path = Path(folder)/'test.html'
    path.write_text(page.read_text().replace('</html>',test+'</html>'))
    result = subprocess.run([chrome,'--headless','--disable-background-networking','--no-first-run',
        '--disable-extensions','--user-data-dir='+folder+'/profile','--dump-dom',path.as_uri()],
        capture_output=True,text=True,timeout=18,check=True)
    title = result.stdout.split('<title>')[1].split('</title>')[0]
    print(title)
    assert title=='TEST-PASS'
