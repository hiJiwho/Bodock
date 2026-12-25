// Bo-dock Native RFW + JS Popup Module Starter

function getInitialState() {
  return {
    schoolName: '학교 정보 불러오기 전',
    classLabel: '동기화 버튼을 눌러주세요',
    mealSummary: '오늘의 급식 미리보기 대기 중',
    counter: 0,
    counterText: '0회',
    statusText: '준비됨 · Bo-dock RFW v0.7.0.0'
  };
}

async function onEvent(name, args, state, sys) {
  const prev = state || getInitialState();

  if (name === 'increment') {
    const nextCount = (prev.counter || 0) + 1;
    if (sys && sys.fs && typeof sys.fs.kvSet === 'function') {
      try {
        await sys.fs.kvSet('ext-starter-rfw', 'counter', nextCount);
      } catch (err) {
        console.debug('[rfw-starter] failed to persist counter:', err);
      }
    }
    return {
      ...prev,
      counter: nextCount,
      counterText: `${nextCount}회`,
      statusText: `카운트 증가 (${nextCount}회)`
    };
  }

  if (name === 'reset') {
    if (sys && sys.fs && typeof sys.fs.kvSet === 'function') {
      try {
        await sys.fs.kvSet('ext-starter-rfw', 'counter', 0);
      } catch (err) {
        console.debug('[rfw-starter] failed to reset counter:', err);
      }
    }
    return {
      ...prev,
      counter: 0,
      counterText: '0회',
      statusText: '카운트가 초기화되었습니다.'
    };
  }

  if (name === 'sync_school') {
    let schoolName = prev.schoolName;
    let classLabel = prev.classLabel;
    let mealSummary = prev.mealSummary;

    if (sys && sys.ipc && typeof sys.ipc.call === 'function') {
      try {
        const profile = await sys.ipc.call('sys-school', 'getProfile', {});
        if (profile) {
          schoolName = profile.schoolName || 'Bo-dock 스마트 스쿨';
          classLabel = `${profile.grade || 1}학년 ${profile.classNo || 1}반 · ${profile.role || 'class'}`;
        }
      } catch (err) {
        console.debug('[rfw-starter] sys-school getProfile failed:', err);
      }

      try {
        const meal = await sys.ipc.call('sys-neis', 'getMeal', { offsetDays: 0 });
        if (meal && Array.isArray(meal.dishes) && meal.dishes.length > 0) {
          mealSummary = meal.dishes.slice(0, 3).join(' · ');
        }
      } catch (err) {
        console.debug('[rfw-starter] sys-neis getMeal failed:', err);
      }
    }

    return {
      ...prev,
      schoolName,
      classLabel,
      mealSummary,
      statusText: '학교 프로필 및 급식 동기화 완료'
    };
  }

  return prev;
}
