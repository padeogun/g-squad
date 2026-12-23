// -------------------------------------------------------------------------------------
// Church setup details (migration 74): the church name, service times, address, website,
// phone, contact email and social media links printed in The Greatness Brief and public
// church outputs. Only the G-Squad Coordinator changes these (enforced in Postgres by
// app.church_settings_guard); every leader reads them.
// -------------------------------------------------------------------------------------
import { useState, type ChangeEvent, type FormEvent } from 'react';
import { Link } from 'react-router-dom';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { TEC } from '../../design-system';
import { supabase } from '../../lib/supabase';
import { friendlyError } from '../../data/errors';
import { useSettings, type Settings } from '../../data/newsletter';
import { safeLink } from '../../../supabase/functions/_shared/newsletter.ts';
import { hasRole, useMe } from '../../auth/useMe';
import { LoadingState } from '../../components/LoadingState';

const { Card, Button, TextField, Notice, Chip } = TEC;

const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const clean = (s: string) => s.trim() || null;

interface ProfileDraft {
  church_display_name: string;
  service_times: string;
  church_address: string;
  church_website: string;
  church_phone: string;
  church_email: string;
  social_instagram: string;
  social_youtube: string;
  social_facebook: string;
  social_x: string;
}

function fromSettings(s: Settings, fallbackName: string): ProfileDraft {
  return {
    church_display_name: s.church_display_name ?? fallbackName,
    service_times: s.service_times ?? '',
    church_address: s.church_address ?? '',
    church_website: s.church_website ?? '',
    church_phone: s.church_phone ?? '',
    church_email: s.church_email ?? '',
    social_instagram: s.social_instagram ?? '',
    social_youtube: s.social_youtube ?? '',
    social_facebook: s.social_facebook ?? '',
    social_x: s.social_x ?? '',
  };
}

function validate(v: ProfileDraft): string | null {
  const urls: [string, string][] = [
    ['Website', v.church_website],
    ['Instagram', v.social_instagram],
    ['YouTube', v.social_youtube],
    ['Facebook', v.social_facebook],
    ['X', v.social_x],
  ];
  for (const [label, raw] of urls) {
    const u = raw.trim();
    if (u && !safeLink(u)) return `${label} must start with https:// and contain no spaces.`;
  }
  const email = v.church_email.trim();
  if (email && !EMAIL_RE.test(email)) return 'Enter a valid contact email address.';
  return null;
}

export function ChurchDetails() {
  const me = useMe();
  const settings = useSettings();
  const church = useQuery({
    queryKey: ['church_row'],
    queryFn: async () => {
      const { data, error } = await supabase.from('churches').select('id, name, slug').maybeSingle();
      if (error) throw error;
      return data;
    },
  });

  if (me.isPending || settings.isPending || church.isPending) return <LoadingState variant="page" />;
  if (settings.error) return <Notice tone="danger">{friendlyError(settings.error)}</Notice>;
  if (!settings.data) return <Notice tone="warn">Church settings could not be loaded.</Notice>;

  const canEdit = hasRole(me.data, 'gsquad_coordinator');
  return (
    <ChurchDetailsForm
      key={settings.data.updated_at}
      settings={settings.data}
      fallbackName={church.data?.name ?? 'The Elevation Church Manchester'}
      canEdit={canEdit}
    />
  );
}

function ChurchDetailsForm({
  settings,
  fallbackName,
  canEdit,
}: {
  settings: Settings;
  fallbackName: string;
  canEdit: boolean;
}) {
  const qc = useQueryClient();
  const initial = fromSettings(settings, fallbackName);
  const [v, setV] = useState<ProfileDraft>(initial);
  const [savedNote, setSavedNote] = useState(false);

  const dirty = (Object.keys(initial) as (keyof ProfileDraft)[]).some((k) => v[k] !== initial[k]);
  const problem = validate(v);

  const save = useMutation({
    mutationFn: async () => {
      const { error } = await supabase
        .from('church_settings')
        .update({
          church_display_name: clean(v.church_display_name),
          service_times: clean(v.service_times),
          church_address: clean(v.church_address),
          church_website: clean(v.church_website),
          church_phone: clean(v.church_phone),
          church_email: clean(v.church_email),
          social_instagram: clean(v.social_instagram),
          social_youtube: clean(v.social_youtube),
          social_facebook: clean(v.social_facebook),
          social_x: clean(v.social_x),
        })
        .eq('church_id', settings.church_id)
        .select('church_id')
        .single();
      if (error) throw error;
    },
    onSuccess: () => {
      setSavedNote(true);
      void qc.invalidateQueries({ queryKey: ['church_settings'] });
      void qc.invalidateQueries({ queryKey: ['issue_content'] });
    },
  });

  const bind = (key: keyof ProfileDraft) => (e: ChangeEvent<HTMLInputElement>) => {
    setSavedNote(false);
    setV((cur) => ({ ...cur, [key]: e.target.value }));
  };

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (!canEdit || problem || !dirty || save.isPending) return;
    save.mutate();
  }

  const displayName = v.church_display_name.trim() || fallbackName;
  const serviceLine = [v.service_times.trim(), v.church_address.trim()].filter(Boolean).join(' · ');
  const contactLine = [v.church_phone.trim(), v.church_email.trim()].filter(Boolean).join(' · ');
  const socials = [
    ['Website', v.church_website.trim()],
    ['Instagram', v.social_instagram.trim()],
    ['YouTube', v.social_youtube.trim()],
    ['Facebook', v.social_facebook.trim()],
    ['X', v.social_x.trim()],
  ].filter(([, url]) => Boolean(url && safeLink(url)));

  const filledCore = [displayName, v.service_times.trim(), v.church_address.trim()].filter(Boolean).length;
  const filledContact = [v.church_website.trim(), v.church_phone.trim(), v.church_email.trim()].filter(Boolean).length;

  return (
    <>
      <section className="bento-hero-grid" aria-label="Church setup overview">
        <div className="bento-hero-card">
          <div className="bento-hero-copy">
            <span className="bento-hero-eyebrow">Administration</span>
            <h1 className="bento-hero-title">Church details</h1>
            <p className="bento-hero-sub">
              Your church&apos;s name, service times, venue address, contact details and social channels. These appear
              automatically in The Greatness Brief masthead and footer.
            </p>
          </div>

          <dl className="bento-hero-metrics">
            <div>
              <dt>Identity</dt>
              <dd>{filledCore} / 3</dd>
              <span>name, times, venue</span>
            </div>
            <div>
              <dt>Contact</dt>
              <dd>{filledContact} / 3</dd>
              <span>web, phone, email</span>
            </div>
            <div>
              <dt>Socials</dt>
              <dd>{socials.filter(([l]) => l !== 'Website').length}</dd>
              <span>active channels</span>
            </div>
          </dl>

          <div className="bento-hero-actions">
            <Link to="/newsletter" className="tec-btn tec-btn-lime tec-btn-sm">
              Open The Greatness Brief →
            </Link>
            <Link to="/admin" className="bento-hero-ghost">
              Reference forms
            </Link>
          </div>
        </div>

        <div className="bento-hero-side">
          <Card
            title="Greatness Brief footer preview"
            action={canEdit ? <Chip tone="ok">Coordinator setup</Chip> : <Chip tone="neutral">View only</Chip>}
          >
            <div className="nl-footer-preview">
              <strong className="nl-footer-preview-name">{displayName}</strong>
              {serviceLine && <p className="nl-footer-preview-line">{serviceLine}</p>}
              {contactLine && <p className="nl-footer-preview-line">{contactLine}</p>}
              {socials.length > 0 && (
                <p className="nl-footer-preview-links">
                  {socials.map(([label]) => label).join(' · ')}
                </p>
              )}
              <p className="nl-footer-preview-note">
                You receive The Greatness Brief as a member of the G-Squad.
              </p>
            </div>
          </Card>
        </div>
      </section>

      {!canEdit && (
        <Notice tone="info" title="View only">
          Only the G-Squad Coordinator can change the church setup details.
        </Notice>
      )}

      <Card title="Public church profile">
        <form className="app-form" onSubmit={onSubmit} noValidate>
          <div className="tec-fields app-grid-2">
            <div className="app-section-divider">
              <span>Identity &amp; worship</span>
            </div>
            <TextField
              id="ch-name"
              label="Church name"
              hint="Shown in the Greatness Brief masthead and footer"
              maxLength={120}
              disabled={!canEdit}
              value={v.church_display_name}
              onChange={bind('church_display_name')}
            />
            <TextField
              id="ch-times"
              label="Service times"
              hint="e.g. Sundays 10:30am"
              maxLength={160}
              disabled={!canEdit}
              value={v.service_times}
              onChange={bind('service_times')}
            />
            <div className="app-field-wide">
              <TextField
                id="ch-address"
                label="Venue address"
                hint="e.g. University of Salford, M6 6PU"
                maxLength={240}
                disabled={!canEdit}
                value={v.church_address}
                onChange={bind('church_address')}
              />
            </div>

            <div className="app-section-divider">
              <span>Contact &amp; website</span>
            </div>
            <TextField
              id="ch-web"
              label="Website"
              hint="https:// only"
              type="url"
              maxLength={500}
              disabled={!canEdit}
              value={v.church_website}
              onChange={bind('church_website')}
            />
            <TextField
              id="ch-phone"
              label="Phone number"
              hint="e.g. +44 161 000 0000"
              type="tel"
              maxLength={40}
              disabled={!canEdit}
              value={v.church_phone}
              onChange={bind('church_phone')}
            />
            <TextField
              id="ch-email"
              label="Public contact email"
              hint="e.g. hello@tecmanchester.org"
              type="email"
              maxLength={120}
              disabled={!canEdit}
              value={v.church_email}
              onChange={bind('church_email')}
            />

            <div className="app-section-divider">
              <span>Social media (optional, https:// only)</span>
            </div>
            <TextField
              id="ch-ig"
              label="Instagram"
              hint="https://instagram.com/..."
              type="url"
              maxLength={500}
              disabled={!canEdit}
              value={v.social_instagram}
              onChange={bind('social_instagram')}
            />
            <TextField
              id="ch-yt"
              label="YouTube"
              hint="https://youtube.com/..."
              type="url"
              maxLength={500}
              disabled={!canEdit}
              value={v.social_youtube}
              onChange={bind('social_youtube')}
            />
            <TextField
              id="ch-fb"
              label="Facebook"
              hint="https://facebook.com/..."
              type="url"
              maxLength={500}
              disabled={!canEdit}
              value={v.social_facebook}
              onChange={bind('social_facebook')}
            />
            <TextField
              id="ch-x"
              label="X (Twitter)"
              hint="https://x.com/..."
              type="url"
              maxLength={500}
              disabled={!canEdit}
              value={v.social_x}
              onChange={bind('social_x')}
            />
          </div>

          {problem && dirty && <Notice tone="warn">{problem}</Notice>}
          {save.isError && <Notice tone="danger">{friendlyError(save.error)}</Notice>}
          {savedNote && <Notice tone="ok">Church details saved. Future Greatness Brief previews and emails will use them.</Notice>}

          {canEdit && (
            <div className="tec-row" style={{ padding: 0 }}>
              <Button type="submit" variant="primary" disabled={!dirty || !!problem || save.isPending}>
                {save.isPending ? 'Saving…' : 'Save church details'}
              </Button>
              {dirty && (
                <Button
                  type="button"
                  variant="quiet"
                  onClick={() => {
                    setV(initial);
                    setSavedNote(false);
                  }}
                >
                  Discard changes
                </Button>
              )}
            </div>
          )}
        </form>
      </Card>
    </>
  );
}
