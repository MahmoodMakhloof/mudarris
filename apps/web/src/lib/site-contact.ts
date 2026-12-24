// How to reach the people who run the platform, as the admin set it (/admin/contact).
import 'server-only';
import { fallbackContact, type SiteContact } from '@/content/contact';
import { serverGet } from './api-server';

/** A change shows within a minute. With the API down and nothing kept from before: the mail that comes with the site. */
export async function siteContact(): Promise<SiteContact> {
  try {
    return await serverGet<SiteContact>('/public/contact', { revalidate: 60 });
  } catch {
    return fallbackContact;
  }
}
