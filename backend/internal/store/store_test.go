package store

import "testing"

func TestNormalizeCategoryMatchText(t *testing.T) {
	got := normalizeCategoryMatchText("  PAYPAL   *XSOLLA\u3000TWITCH  ")
	want := "paypal *xsolla twitch"
	if got != want {
		t.Fatalf("normalizeCategoryMatchText() = %q, want %q", got, want)
	}
}

func TestCategoryDirectionForAmount(t *testing.T) {
	if got := categoryDirectionForAmount(100); got != "income" {
		t.Fatalf("categoryDirectionForAmount(100) = %q, want income", got)
	}
	if got := categoryDirectionForAmount(-100); got != "expense" {
		t.Fatalf("categoryDirectionForAmount(-100) = %q, want expense", got)
	}
	if got := categoryDirectionForAmount(0); got != "expense" {
		t.Fatalf("categoryDirectionForAmount(0) = %q, want expense", got)
	}
}

func TestPreferredScrapeAccountKey(t *testing.T) {
	if got := preferredScrapeAccountKey("16801800853245", "fallback"); got != "16801800853245" {
		t.Fatalf("preferredScrapeAccountKey(item, fallback) = %q, want item account key", got)
	}
	if got := preferredScrapeAccountKey("   ", "fallback"); got != "fallback" {
		t.Fatalf("preferredScrapeAccountKey(blank, fallback) = %q, want fallback", got)
	}
}
