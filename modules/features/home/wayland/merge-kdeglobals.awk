# merge-kdeglobals.awk <current> <defaults>
# Prints <defaults>, with the dialog layout KDE saved in <current> winning over the one in <defaults>.
BEGIN { dialog = "[KFileDialog Settings]" }
/^\[/ { section = $0 }
FILENAME == ARGV[1] {
  if (section == dialog && /=/) saved[substr($0, 1, index($0, "=") - 1)] = $0
  next
}
$0 == dialog {
  print
  for (key in saved) print saved[key]
  next
}
section == dialog && /=/ && substr($0, 1, index($0, "=") - 1) in saved { next }
{ print }
