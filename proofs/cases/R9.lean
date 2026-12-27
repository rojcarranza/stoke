import Rules.R9

/-! Answers each case of R9.txt with the definitions that R9 is proved for. wait.py describes the words of a case. -/

partial def main : IO UInt32 := do
  let line ← (← IO.getStdin).getLine
  if line.isEmpty then return 0
  match answerCase line.trimAscii.toString with
  | .ok said => IO.println said
  | .error why => IO.eprintln s!"{why}: {line}"; return 1
  main
