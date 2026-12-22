// -------------------------------------------------------------------------------------
// Breadcrumb trail for detail and edit screens: replaces ad-hoc "All projects" / "Back"
// links with a consistent, accessible navigation trail above the page heading.
// -------------------------------------------------------------------------------------
import { Fragment } from 'react';
import { Link } from 'react-router-dom';

export interface BreadcrumbItem {
  label: string;
  to?: string;
}

export function Breadcrumb({ items }: { items: BreadcrumbItem[] }) {
  return (
    <nav className="app-breadcrumb" aria-label="Breadcrumb">
      <ol>
        {items.map((item, idx) => {
          const isLast = idx === items.length - 1;
          return (
            <Fragment key={`${item.label}-${idx}`}>
              {idx > 0 && (
                <li className="app-breadcrumb-sep" aria-hidden="true">
                  ›
                </li>
              )}
              <li>
                {item.to && !isLast ? (
                  <Link to={item.to}>{item.label}</Link>
                ) : (
                  <span aria-current={isLast ? 'page' : undefined}>{item.label}</span>
                )}
              </li>
            </Fragment>
          );
        })}
      </ol>
    </nav>
  );
}
