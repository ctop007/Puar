import assert from 'node:assert/strict';

// Use the gallery's own DOM fixture and hash renderer. The fixture supplies native
// anchor navigation explicitly and records the focus/scroll requests after arrival.
export function verifyReviewRoutes(loadGallery) {
  const {ui, location, groups} = loadGallery();
  const ids = new Set(groups.flatMap(([group, , , , , states]) =>
    states.map((_,i) => 'D' + group + '-' + String(i+1).padStart(2,'0'))));
  let linkedStates = 0, links = 0;
  for (const page of ids) {
    location.hash = page;
    const targets = Array.from(ui.pathLinks.children, link => {
      assert.equal(link.tag,'a',page);
      assert.match(link.textContent,/\S/u,page);
      assert.match(link.href,/^#D\d\d-\d\d$/,page);
      const target = link.href.slice(1);
      assert.ok(ids.has(target),page+' links to unknown board '+target);
      assert.notEqual(target,page,page+' links to itself');
      return target;
    });
    assert.equal(new Set(targets).size,targets.length,page+' repeats a destination');
    assert.equal(ui.reviewPath.hidden,targets.length===0,page+' stale navigation');
    if (targets.length) linkedStates++;
    links += targets.length;
  }

  let focuses=0, scrolls=0;
  ui.plate.focus = options => { assert.equal(options.preventScroll,true); focuses++; };
  ui.plate.scrollIntoView = options => { assert.equal(options.block,'start'); scrolls++; };
  function follow(target) {
    const source=location.hash;
    const link=ui.pathLinks.children.find(a=>a.href==='#'+target);
    assert.ok(link,source+' must lead to '+target);
    const before=focuses;
    link.fire('click');
    location.hash=link.href;
    assert.equal(ui.index.textContent.split(' · ')[0],target);
    assert.equal(focuses,before+1);
    assert.equal(scrolls,focuses);
  }
  function path(...stops) {
    location.hash=stops[0];
    for(const target of stops.slice(1))follow(target);
  }
  const modules=['D02-01','D03-01','D04-01','D05-01','D06-01','D07-01','D08-01','D09-01','D10-14','D11-01'];
  for(const target of modules)path('D01-01',target);
  for(const target of ['D03-01','D04-01'])path('D02-01','D02-02',target);
  path('D02-02','D05-11','D05-08');
  path('D05-01','D05-02','D05-03','D05-08');
  path('D07-01','D07-11','D06-09','D07-12','D07-06','D07-11','D08-09','D07-12');
  path('D07-11','D07-12');
  path('D07-11','D07-13','D07-12');
  path('D07-01','D07-14','D07-01','D07-15','D07-01');
  path('D07-01','D07-07','D07-08','D07-07');
  path('D09-01','D09-06','D09-01','D09-02','D09-03','D09-10','D09-04');
  path('D09-01','D09-12','D09-05','D09-11','D09-13');
  path('D10-14','D10-13','D10-14','D10-03','D10-16','D10-17','D10-18','D10-10');
  path('D10-14','D10-15','D10-14');

  location.hash='D01-04';
  assert.equal(ui.appearance.textContent,'切换亮色');
  follow('D07-01');
  assert.equal(ui.art.getAttribute('src'),'../boards/spec/D07-01-alt.svg');
  assert.equal(ui.appearance.textContent,'切换亮色');
  ui.appearance.fire('click');
  follow('D07-11');
  assert.equal(ui.art.getAttribute('src'),'../boards/spec/D07-11.svg');
  return {linkedStates, links};
}
