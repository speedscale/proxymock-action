import { test, expect } from '@playwright/test';

// BROKEN=1 renames the lamp, which this journey must catch.
test('shopper sees the items', async ({ page }) => {
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Shop' })).toBeVisible();
  await expect(page.getByRole('listitem')).toHaveText(['lamp', 'notebook']);
});
