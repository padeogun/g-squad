// Phone notifications on this device, for the screens (the work is in lib/push.ts).
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { pushState, sendTestPush, turnPushOff, turnPushOn } from '../lib/push';

const KEY = ['push-state'];

export function usePushState(enabled = true) {
  // Read afresh on every visit: permission can change in the device's settings at any time.
  return useQuery({ queryKey: KEY, queryFn: pushState, enabled, staleTime: 0 });
}

export function usePushActions() {
  const qc = useQueryClient();
  const onSettled = () => void qc.invalidateQueries({ queryKey: KEY });
  // The card says what happened, so none of these uses the "Changes saved" banner.
  const meta = { banner: false as const };
  return {
    on: useMutation({ mutationFn: turnPushOn, onSettled, meta }),
    off: useMutation({ mutationFn: turnPushOff, onSettled, meta }),
    test: useMutation({ mutationFn: sendTestPush, meta }),
  };
}
