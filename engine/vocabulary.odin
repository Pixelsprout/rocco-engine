package engine

// Host names for the generated vocabulary types. The glue names each record
// by the path that reaches it from a provided function. A record shared by
// several paths takes the name of the first, so Vec3 is the pos of a Play's
// Place, Quat is a Collider's rot, Rgb is a Draw's glow, a step result is a
// Roc_Init and Rgba is an Emitter end colour. A Prefab node in a Manifest
// entry reaches the Collider shape first, so its tag is named from there. A
// nominal type keeps its own name, so Element is Roc_VocabularyElement and
// Node is Roc_VocabularyNode. The
// glue names the fields of a Panel and a Group _0 (the config, or the Group's
// id and Pose) and _1 (the children). A Draw's pose is a Draw_Pose, because the host's
// Pose is a position and a rot.
Config :: Roc_Init_Arg0
Person_System :: Roc_Init_Arg0_System
Config_Saved :: Roc_Init_Arg0_Saved
Start_Time :: Roc_Init_Arg0_Started
Launch :: Roc_Launch
Window :: Roc_Launch_Window
Msaa :: Roc_Launch_Window_Samples
Capacity :: Roc_Launch_Capacity
Init_Result :: Roc_Init
Input :: Roc_Step_Arg1
Gamepad :: Roc_Step_Arg1_Gamepads
Input_Pointer :: Roc_Step_Arg1_Pointer
Step_Result :: Roc_Step
Command :: Roc_Init_Commands
Load_Command :: Roc_Init_Commands_Load
Play_Command :: Roc_Init_Commands_Play
Tell_Command :: Roc_Init_Commands_Tell
Tell_Bytes_Command :: Roc_Init_Commands_TellBytes
Save_Value_Command :: Roc_Init_Commands_SaveValue
Save_Prefab_Command :: Roc_Init_Commands_SavePrefab
Save_Prefab_Edit :: Roc_Init_Commands_SavePrefab_Edits
Save_Prefab_Fields :: Roc_Init_Commands_SavePrefab_Edits_SetFields
Save_Prefab_Field :: Roc_Init_Commands_SavePrefab_Edits_SetFields_Fields
Save_Prefab_Vec3 :: Roc_Init_Commands_SavePrefab_Edits_SetFields_Pos
Save_Prefab_Add :: Roc_Init_Commands_SavePrefab_Edits_AddNode
Save_Prefab_Node :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node
Save_Prefab_Move :: Roc_Init_Commands_SavePrefab_Edits_MoveNode
Save_Prefab_Parent :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Parent
Save_Prefab_Place :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Place
Prefab_Save :: Roc_Step_Arg1_Saves
Prefab_Save_Result :: Roc_Step_Arg1_Saves_Result
Prefab_Save_Failure :: Roc_Step_Arg1_Saves_Result_Failed
Prefab_Save_Failure_Tag :: Roc_Step_Arg1_Saves_Result_Failed_Tag
Paste_Entry :: Roc_Step_Arg1_Pastes
Copy_Result :: Roc_Step_Arg1_Copies
Value_Entry :: Roc_Step_Arg1_Values
Value_Result_Tag :: Roc_Step_Arg1_Values_Result_Tag
Value_Failure :: Roc_Step_Arg1_Values_Result_Failed
Value_Failure_Tag :: Roc_Step_Arg1_Values_Result_Failed_Tag
Restart_Failure :: Roc_Step_Arg1_Restarts
Restart_Failure_Tag :: Roc_Step_Arg1_Restarts_Tag
Folder_Entry :: Roc_Step_Arg1_Folders
Folder_Answer_Tag :: Roc_Step_Arg1_Folders_Result_Tag
Folder_Failure_Tag :: Roc_Step_Arg1_Folders_Result_Failed_Tag
Folder_Holds_Tag :: Roc_Step_Arg1_Folders_Result_Found_Holds
Choose_Folder_Command :: Roc_Init_Commands_ChooseFolder
Choice_Entry :: Roc_Step_Arg1_Choices
Choice_Tag :: Roc_Step_Arg1_Choices_Tag
Choice_Failure_Tag :: Roc_Step_Arg1_Choices_Failed_Tag
Link_Entry :: Roc_Step_Arg1_Links
Make_Project_Command :: Roc_Init_Commands_MakeProject
Project_Entry :: Roc_Step_Arg1_Projects
Project_Answer_Tag :: Roc_Step_Arg1_Projects_Result_Tag
Project_Failure_Tag :: Roc_Step_Arg1_Projects_Result_Failed_Tag
Place :: Roc_Init_Commands_Play_At
Place_Tag :: Roc_Init_Commands_Play_At_Tag
Place_At :: Roc_Init_Commands_Play_At_At
Manifest_Entry :: Roc_Loaded_Arg2
Manifest_Clip :: Roc_Loaded_Arg2_Clips
Manifest_Size :: Roc_Loaded_Arg2_Size
Manifest_Bounds :: Roc_Loaded_Arg2_Bounds
Manifest_Content :: Roc_Loaded_Arg2_Content
Manifest_Content_Tag :: Roc_Loaded_Arg2_Content_Tag
Prefab_Node_Entry :: Roc_Loaded_Arg2_Content_Prefab
Prefab_Kind :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Kind
Prefab_Kind_Tag :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Kind_Tag
Prefab_Property_Entry :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Properties
Prefab_Property_Entry_Value :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Properties_Value
Prefab_Property_Entry_Tag :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Properties_Value_Tag
Prefab_Light_Tag :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Kind_Light_Tag
Prefab_Speaker_Repeat :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Kind_Speaker_Repeat
Heightfield_Grid :: Roc_Loaded_Arg2_Content_Heightfield
World_Content :: Roc_Loaded_Arg2_Content_World
World_Grid_Square :: Roc_Loaded_Arg2_Content_World_Grid_Squares
Query_Results :: Roc_Step_Arg2
Contact :: Roc_Step_Arg2_Contacts
Ray_Hit :: Roc_Step_Arg2_Rays
Overlap_Hit :: Roc_Step_Arg2_Overlaps
Port_Message :: Roc_Step_Arg2_Ports
Port_Bytes :: Roc_Step_Arg2_PortBytes
Ui_Results :: Roc_Step_Arg2_Ui
Scroll_Size :: Roc_Step_Arg2_Ui_Scroll
Scene :: Roc_View
Small_Scene :: Roc_View_SmallScenes
Small_Scene_Update :: Roc_View_SmallScenes_Update
Debug :: Roc_View_Debug
Debug_Line :: Roc_View_Debug_Lines
Debug_Line_Depth :: Roc_View_Debug_Lines_Depth
Debug_Text :: Roc_View_Debug_Texts
Shadow :: Roc_View_Shadow
Shadow_Filter :: Roc_View_Shadow_Filter
Environment :: Roc_View_Environment
Tone_Map :: Roc_View_Environment_ToneMap
Fog :: Roc_View_Environment_Fog
Sky_Blend :: Roc_View_Environment_SkyBlend
Bloom :: Roc_View_Environment_Bloom
Node :: Roc_VocabularyNode
Node_Tag :: Roc_VocabularyNode_Tag
Group :: Roc_VocabularyNode_Group
Attach :: Roc_VocabularyNode_Attach
Attach_Config :: Roc_VocabularyNode_Attach_0
Scatter_Node :: Roc_VocabularyNode_Scatter
Draw :: Roc_VocabularyNode_Draw
Draw_Pose :: Roc_VocabularyNode_Draw_Pose
Collider :: Roc_VocabularyNode_Collider
Speaker :: Roc_VocabularyNode_Speaker
Speaker_Repeat :: Roc_VocabularyNode_Speaker_Repeat
Prefab_Node :: Roc_VocabularyNode_Prefab
Prefab_Change :: Roc_VocabularyNode_Prefab_Changes
Query :: Roc_View_Queries
Query_Tag :: Roc_View_Queries_Tag
Query_Raycast :: Roc_View_Queries_Raycast
Query_Overlap :: Roc_View_Queries_Overlap
Light :: Roc_VocabularyNode_Light
Collider_Shape :: Roc_VocabularyNode_Collider_Shape
Collider_Shape_Tag :: Roc_Init_Commands_SavePrefab_Edits_AddNode_Node_Kind_Collider_Tag
Vec3 :: Roc_Init_Commands_Play_At_At_Pos
Quat :: Roc_VocabularyNode_Collider_Rot
Rgb :: Roc_VocabularyNode_Draw_Glow
Scene_Camera :: Roc_View_Camera
Cursor :: Roc_View_Cursor
Rgba :: Roc_VocabularyNode_Emitter_EndColour
Element :: Roc_VocabularyElement
Element_Tag :: Roc_VocabularyElement_Tag
Panel_Config :: Roc_VocabularyElement_Panel_0
Sizing :: Roc_VocabularyElement_Panel_0_Height
Sizing_Tag :: Roc_VocabularyElement_Panel_0_Height_Tag
Sizing_Range :: Roc_VocabularyElement_Panel_0_Height_Fit
Pad :: Roc_VocabularyElement_Panel_0_Pad
Direction :: Roc_VocabularyElement_Panel_0_Direction
Child_Align :: Roc_VocabularyElement_Panel_0_ChildAlign
Align :: Roc_VocabularyElement_Panel_0_ChildAlign_X
Floating :: Roc_VocabularyElement_Panel_0_Floating
Floating_Tag :: Roc_VocabularyElement_Panel_0_Floating_Tag
Float_Config :: Roc_VocabularyElement_Panel_0_Floating_Float
Attach_Point :: Roc_VocabularyElement_Panel_0_Floating_Float_Attach
Float_To :: Roc_VocabularyElement_Panel_0_Floating_Float_To
Panel_Border :: Roc_VocabularyElement_Panel_0_Border
Overflow :: Roc_VocabularyElement_Panel_0_Overflow
Overflow_Tag :: Roc_VocabularyElement_Panel_0_Overflow_Tag
Panel_Image :: Roc_VocabularyElement_Panel_0_Image
Panel_Image_Tag :: Roc_VocabularyElement_Panel_0_Image_Tag
Panel_Image_Show :: Roc_VocabularyElement_Panel_0_Image_Show
// The Vocabulary's Image. The host's Image is a slot of the Image table.
Image_Ref :: Roc_VocabularyElement_Panel_0_Image_Show_0
Image_Region :: Roc_VocabularyElement_Panel_0_Image_Show_0_Region
Image_Region_Tag :: Roc_VocabularyElement_Panel_0_Image_Show_0_Region_Tag
Image_Px :: Roc_VocabularyElement_Panel_0_Image_Show_0_Region_Px
Image_Filter :: Roc_VocabularyElement_Panel_0_Image_Show_0_Filter
Image_Fit :: Roc_VocabularyElement_Panel_0_Image_Show_1
Text :: Roc_VocabularyElement_Text
Text_Wrap :: Roc_VocabularyElement_Text_Wrap
Text_Font :: Roc_VocabularyElement_Text_Font

Emitter :: Roc_VocabularyNode_Emitter
Particle_Blend :: Roc_VocabularyNode_Emitter_Blend
Burst_Command :: Roc_Init_Commands_Burst

Manifest_Scatter :: Roc_Loaded_Arg2_Scatters
Manifest_Scatter_Mesh :: Roc_Loaded_Arg2_Scatters_Meshes
Manifest_Scatter_Point :: Roc_Loaded_Arg2_Scatters_Meshes_Points
// rocco_web_system in scripts/web/rocco_web.c returns these numbers.
#assert(int(Person_System.MacOS) == 0 && int(Person_System.Other) == 1 && int(Person_System.Windows) == 2)
