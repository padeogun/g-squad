// -------------------------------------------------------------------------------------
// PageHeader: pairs the TEC SectionHeading with an optional Breadcrumb above it and a
// right-aligned actions slot beside it so primary CTAs sit at the top of the screen
// instead of buried inside a card halfway down.
// -------------------------------------------------------------------------------------
import type { ReactNode } from 'react';
import { TEC } from '../design-system';
import { Breadcrumb, type BreadcrumbItem } from './Breadcrumb';

const { SectionHeading } = TEC;

export function PageHeader({
  eyebrow,
  title,
  rule = true,
  breadcrumb,
  actions,
  children,
}: {
  eyebrow?: string;
  title: string;
  rule?: boolean;
  breadcrumb?: BreadcrumbItem[];
  actions?: ReactNode;
  children?: ReactNode;
}) {
  return (
    <header className="app-page-header">
      {breadcrumb && breadcrumb.length > 0 && <Breadcrumb items={breadcrumb} />}
      <div className="app-page-head-row">
        <SectionHeading eyebrow={eyebrow} title={title} rule={rule}>
          {children}
        </SectionHeading>
        {actions && <div className="app-page-actions">{actions}</div>}
      </div>
    </header>
  );
}
