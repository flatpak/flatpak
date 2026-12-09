#include "config.h"

#include "flatpak-repo-utils-private.h"
#include "flatpak-variant-private.h"
#include "flatpak-variant-impl-private.h"

static char *
checksum_to_string (VarChecksumRef checksum)
{
  g_assert_cmpuint (var_checksum_get_length (checksum), ==, OSTREE_SHA256_DIGEST_LEN);
  return ostree_checksum_from_bytes (var_checksum_peek (checksum));
}

int
main (int argc, char **argv)
{
  g_autoptr(GFile) dir = NULL;
  g_autoptr(OstreeRepo) repo = NULL;
  g_autoptr(GVariant) index = NULL;
  g_autoptr(GError) error = NULL;
  VarSummaryIndexSubsummariesRef entries;

  g_assert_cmpint (argc, ==, 2);
  dir = g_file_new_for_path (argv[1]);
  repo = ostree_repo_new (dir);
  g_assert_true (ostree_repo_open (repo, NULL, &error));
  index = flatpak_repo_load_summary_index (repo, &error);
  g_assert_no_error (error);
  entries = var_summary_index_get_subsummaries (var_summary_index_from_gvariant (index));
  size_t n = var_summary_index_subsummaries_get_length (entries);
  for (size_t i = 0; i < n; i++)
    {
      VarSummaryIndexSubsummariesEntryRef entry = var_summary_index_subsummaries_get_at (entries, i);
      VarSubsummaryRef subsummary = var_summary_index_subsummaries_entry_get_value (entry);
      g_autofree char *to = checksum_to_string (var_subsummary_get_checksum (subsummary));
      VarArrayofChecksumRef history = var_subsummary_get_history (subsummary);
      size_t len = var_arrayof_checksum_get_length (history);

      for (size_t j = 0; j < len; j++)
        {
          VarChecksumRef source = var_arrayof_checksum_get_at (history, j);
          g_autofree char *from = checksum_to_string (source);
          g_print ("%s-%s.delta\n", from, to);
        }
    }

  return 0;
}
