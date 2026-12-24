-- YT-MP3: download a YouTube video's audio as MP3 (with cover art and
-- clean song/artist names, plus album info from MusicBrainz) and add it to Music.

on isYouTubeURL(t)
	return (t starts with "http") and ((t contains "youtube.com/") or (t contains "youtu.be/"))
end isYouTubeURL

on run
	-- Pre-fill the box with a YouTube link from the clipboard, if there is one
	set theURL to ""
	try
		set clip to (the clipboard as text)
		if my isYouTubeURL(clip) then set theURL to clip
	end try

	activate
	try
		set theURL to text returned of (display dialog "YouTube link to download as MP3 and add to Music:" default answer theURL with title "YT-MP3" buttons {"Cancel", "Download"} default button "Download")
	on error number -128
		return
	end try

	-- trim surrounding whitespace / newlines
	set theURL to do shell script "printf %s " & quoted form of theURL & " | tr -d '[:space:]'"
	if theURL is "" then return

	display notification "Downloading audio…" with title "YT-MP3"

	try
		set cmd to "export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; " & ¬
			"yt-dlp -x --audio-format mp3 --no-playlist --no-simulate " & ¬
			"--embed-thumbnail --embed-metadata --convert-thumbnails jpg " & ¬
			"--ppa \"ThumbnailsConvertor+FFmpeg_o:-c:v mjpeg -vf crop=\\\"'if(gt(ih,iw),iw,ih)':'if(gt(iw,ih),ih,iw)'\\\"\" " & ¬
			"--replace-in-metadata title '\\s*[(\\[][^)\\]]*\\b(Official|Lyrics?|Audio|Visuali[sz]er|Video|HD|HQ|4K)\\b[^)\\]]*[)\\]]' '' " & ¬
			"--parse-metadata 'title:(?P<artist>.+?) - (?P<title>.+)' " & ¬
			"--print after_move:filepath " & ¬
			"-o \"$HOME/Downloads/%(artist&{} - |)s%(title)s.%(ext)s\" " & quoted form of theURL
		set out to do shell script cmd
		set filePath to last paragraph of out
		if filePath is "" then error "yt-dlp did not report a file path."

		-- Fill in album, year, genre, track number and official cover from MusicBrainz.
		-- If nothing confident is found the file is left as it is.
		display notification "Looking up album info…" with title "YT-MP3"
		try
			set helper to POSIX path of (path to me) & "Contents/Resources/mbtag.py"
			do shell script "export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; /usr/bin/python3 -I " & quoted form of helper & " tag " & quoted form of filePath
		end try
		set theFile to (POSIX file filePath) as alias
		with timeout of 600 seconds
			tell application "Music"
				launch
				set newTrack to add theFile
				set songLabel to (name of newTrack) & " — " & (artist of newTrack)
				if (album of newTrack) is not "" then set songLabel to songLabel & return & "Album: " & (album of newTrack)
			end tell
		end timeout

		display notification songLabel with title "YT-MP3" subtitle "Added to Music"
		activate
		display dialog "Added to Music:" & return & return & songLabel with title "YT-MP3" buttons {"OK"} default button "OK" giving up after 15
	on error errMsg number errNum
		if errNum is -128 then return
		activate
		display dialog "Download failed:" & return & return & errMsg with title "YT-MP3" buttons {"OK"} default button "OK" with icon stop
	end try
end run
