# Timelapse Studio guide

Timelapse Studio turns a folder of photos exported from Lightroom into a timelapse video. Your photos are never changed.

## Getting started

Getting started lists six first steps and ticks each one off when you do it. On the start screen it is a card in the corner; in the editor it is the Getting started tab of the drawer under the preview, where each step has a button that does it for you. Click a step to see where it is done, or its circle to tick it yourself. Help ▸ Show Getting Started brings it back.

## Open a folder

Export your edited photos from Lightroom as JPEG, TIFF, HEIC or PNG, then drop the folder on the window or click Choose Folder (⌘O). The app orders the photos by capture time and lists missing, duplicate and damaged ones before you open it in the editor.

## Play it back

Press Space or click Play under the preview to play the video at its frame rate. Use ← and → to move one frame, or ten with Shift. The frame rate menu next to the frame counter sets 24, 25, 30 or 60 fps.

## Compare before and after

Press B, or use the Before and After buttons under the preview, to see the photos without the app's corrections. Full photo shows the whole picture with the pan frames; Video frame shows only what the video will show.

## Remove flicker

Deflicker in the Adjustments panel evens out brightness between frames and is on by default. Strength 100% removes the most flicker; Smoothing between 15 and 25 frames works for most sequences. More smoothing removes slower flicker but can flatten real changes in the light.

## Exposure keyframes

Press K, or click Keyframe above the timeline, to add an exposure keyframe at the playhead. Select a keyframe to change its Exposure, Temp and Tint in Exposure Ramp; the app blends smoothly between keyframes. Use ↑ and ↓ to jump between keyframes and Delete to remove one.

## Slow pan and zoom

Turn on Slow pan in Pan & Zoom to move or zoom between a Start frame and an End frame. Drag the frames on the preview, or type X, Y and Width. Swap reverses the move and Hold still keeps the Start frame.

## Trim the video

Press I to start the video at the playhead and O to end it there, or drag the handles at the ends of the timeline. Use all frames puts the whole sequence back. You can also tell the assistant "start the video at 0:05" or "end at frame 300"; times count from the first photo.

## Export the video

Click Export in the toolbar (⌘E). HEVC 10-bit is small and sharp for sharing, H.264 plays everywhere (up to 4K), and ProRes is best for more editing. Choose the size and frame rate, then the name and folder.

## Keyboard shortcuts

- Space: play or pause
- ← →: one frame (Shift: ten frames)
- K: add a keyframe; ↑ ↓: previous or next keyframe; Delete: remove it
- I, O: start or end the video here
- B: compare before and after
- ⌘E: export; ⌘O: open a folder; ⌘Z: undo; ⇧⌘Z: redo
- ⌘K: command bar; ⌘?: ask Timelapse Studio in the drawer

## Common problems

- Flicker: brightness pulses from frame to frame. Leave Deflicker on and raise Strength to 100%. If you shot with auto exposure or Lightroom Auto settings, the edits differ between photos; sync the same settings to every photo in Lightroom and export again.
- Brightness jumps: a sudden step in brightness usually means one photo was edited differently. Check the photos named by Check sequence in Lightroom, or add exposure keyframes around the jump.
- Colour jumps: deflicker fixes brightness only. Colour jumps come from Auto white balance in the camera or Lightroom; set one white balance for all photos and export again, or use Temp and Tint keyframes.
- Missing frames: the sidebar lists shots the camera skipped. The video skips a little there; there is nothing to fix in the app.
- Duplicates: identical photos are left out by default. Use or Leave out in the sidebar changes that.
- Damaged photos: photos that can't be read are left out. Export them again from Lightroom; the app notices when you switch back to it.
- Soft video: the tightest pan frame is narrower than the video size. Use a wider frame or a smaller video size.
- The video jumps or shakes: check for missing shots, photos of a different size, and brightness jumps. A tripod that moved can't be fixed in the app.
- Export is greyed out: open a folder first, and make sure the trimmed range has frames.

## Ask Timelapse Studio

Press ⌘K, or click ? at the right of the toolbar, to open the command bar over the preview. Tell it what to do, such as "remove the flicker", "strength 100%", "add a slow pan", "start the video at 0:05", "make it 1080p" or "export for Instagram". Each change is made at once and shown as a card with Undo; ⌘Z undoes it too. Exporting and leaving photos out wait until you click Confirm. After a few seconds the bar shrinks to a small pill with Undo all.

Questions and longer answers continue in the drawer under the preview. Type in its "Ask or tell Timelapse Studio…" field, press ⌘?, or click the ? next to an Adjustments section to ask about that section. Changes the assistant suggests in the drawer are buttons; nothing changes until you click one.

## Privacy

Everything runs on your Mac. Ask Timelapse Studio uses Apple's on-device model, so your questions and photos never leave your Mac.
