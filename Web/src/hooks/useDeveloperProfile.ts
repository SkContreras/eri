import { useEffect, useState } from 'react';
import { developerProfileCache } from '../data/developerProfile';

export function useDeveloperProfile() {
  const [profile, setProfile] = useState(developerProfileCache.read);

  useEffect(() => {
    let active = true;
    const lease = developerProfileCache.acquire();
    lease.promise.then(
      value => { if (active) setProfile(value); },
      () => { if (active) setProfile(null); },
    );
    return () => {
      active = false;
      lease.release();
    };
  }, []);

  return profile;
}
