// What Apple added to classes after iOS 16.5, up to iOS 18.0, and what Claude, ChatGPT and Grok ask of any object: a class, then its
// methods; "+" is for those of the class itself, "?" for names that iOS 16.5 knows from some other class.
import Foundation

/// Reports which of them neither iOS 16 nor Encore has.
func checkMethods(_ report: (String) -> Void) {
    var classes: [String] = [], methods = 0
    for line in newer.split(separator: "\n") {
        let words = line.split(separator: " ").map(String.init)
        guard let type = NSClassFromString(words[0]) else { classes.append(words[0]); continue }
        let missing = words.dropFirst().filter { word in
            let ofClass = word.hasPrefix("+"), name = word.dropFirst(ofClass ? 1 : 0)
            return class_getInstanceMethod(ofClass ? object_getClass(type) : type, NSSelectorFromString(String(name.hasSuffix("?") ? name.dropLast() : name))) == nil
        }
        methods += words.count - 1 - missing.count
        if !missing.isEmpty { report("     missing in \(words[0]): \(missing.joined(separator: " "))") }
    }
    report("     \(methods) newer methods are there; classes that are not: \(classes.joined(separator: " "))")
}

private let newer = """
ASAuthorizationPlatformPublicKeyCredentialAssertion attachment? setAttachment:?
ASAuthorizationPlatformPublicKeyCredentialRegistration attachment? setAttachment:?
ASAuthorizationSecurityKeyPublicKeyCredentialAssertion appID?
ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest appID?
ASAuthorizationSecurityKeyPublicKeyCredentialRegistration setTransports:? transports?
ASAuthorizationWebBrowserPublicKeyCredentialManager init?
ASOneTimeCodeCredential code? initWithCode:? setCode:?
ASOneTimeCodeCredentialIdentity label? setLabel:?
ASPasskeyAssertionCredential credentialID? setSignature:? signature?
ASPasskeyCredentialIdentity credentialID?
ASPasskeyCredentialRequest setExcludedCredentials:? setUserVerificationPreference:? userVerificationPreference?
ASPasskeyCredentialRequestParameters setAllowedCredentials:? setUserVerificationPreference:? userVerificationPreference?
ASPasskeyRegistrationCredential credentialID?
ASSettingsHelper +openCredentialProviderAppSettingsWithCompletionHandler:
ASWebAuthenticationSession initWithURL:callback:completionHandler: setAdditionalHeaderFields:
ASWebAuthenticationSessionCallback +callbackWithCustomScheme: +callbackWithHTTPSHost:path:
AVAssetVariantAudioRenditionSpecificAttributes immersive
AVAssetWriterInputTaggedPixelBufferGroupAdaptor initWithAssetWriterInput:sourcePixelBufferAttributes:? pixelBufferPool?
AVAudioApplication +requestRecordPermissionWithCompletionHandler: +setSharedInstance:? +sharedInstance? isInputMuted recordPermission? setInputMuted:error:
AVAudioFile close? isOpen?
AVAudioInputNode setVoiceProcessingOtherAudioDuckingConfiguration: voiceProcessingOtherAudioDuckingConfiguration
AVAudioSession renderingMode?
AVCaption setText:? setTimeRange:? text? timeRange?
AVCaptionConversionValidator setStatus:? setTimeRange:? status? timeRange? warnings?
AVCaptionGroup setTimeRange:? timeRange?
AVCaptionRegion encodeWithCoder:? identifier? isEqual:? mutableCopyWithZone:? origin? setIdentifier:? setOrigin:? setSize:? size?
AVCaptionRenderer bounds? setBounds:?
AVCaptionRendererScene setTimeRange:? timeRange?
AVCaptionRuby alignment? position? setAlignment:? setPosition:? setText:? text?
AVCaptureConnection setVideoRotationAngle: videoRotationAngle
AVCaptureControl enabled? isEnabled? setEnabled:?
AVCaptureDevice displayVideoZoomFactorMultiplier
AVCaptureDeviceInput isMultichannelAudioModeSupported: setMultichannelAudioMode:
AVCaptureDeviceRotationCoordinator device? initWithDevice:previewLayer: previewLayer? setDevice:? setPreviewLayer:? videoRotationAngleForHorizonLevelCapture videoRotationAngleForHorizonLevelPreview
AVCaptureEvent phase? setPhase:?
AVCaptureEventInteraction enabled? initWithEventHandler:? isEnabled? setEnabled:?
AVCaptureIndexPicker accessibilityIdentifier? localizedTitle? selectedIndex? setAccessibilityIdentifier:? setSelectedIndex:?
AVCapturePhotoOutput isFastCapturePrioritizationSupported? isResponsiveCaptureSupported isShutterSoundSuppressionSupported isZeroShutterLagSupported? setFastCapturePrioritizationEnabled:? setResponsiveCaptureEnabled: setZeroShutterLagEnabled:?
AVCapturePhotoOutputReadinessCoordinator delegate? setDelegate:?
AVCapturePhotoSettings setShutterSoundSuppressionEnabled:
AVCaptureResolvedPhotoSettings setFastCapturePrioritizationEnabled:?
AVCaptureSession setConfiguresApplicationAudioSessionToMixWithOthers:
AVCaptureSlider accessibilityIdentifier? localizedTitle? setAccessibilityIdentifier:? setValue:? value?
AVCaptureSystemExposureBiasSlider initWithDevice:?
AVCaptureSystemZoomSlider initWithDevice:?
AVContentKey revoke?
AVExternalStorageDevice +authorizationStatus? displayName? isConnected? setDisplayName:? setUuid:? uuid?
AVExternalStorageDeviceDiscoverySession +isSupported? +setSupported:? +sharedSession? +supported?
AVMetricContentKeyRequestEvent mediaType? setMediaType:?
AVMetricErrorEvent error? setError:?
AVMetricEvent date? sessionID? setDate:? setSessionID:?
AVMetricHLSMediaSegmentRequestEvent mediaType? setMediaType:? setUrl:? url?
AVMetricHLSPlaylistRequestEvent mediaType? setMediaType:? setUrl:? url?
AVMetricMediaResourceRequestEvent setUrl:? url?
AVMetricPlayerItemLikelyToKeepUpEvent setVariant:?
AVMetricPlayerItemRateChangeEvent rate? setRate:? setVariant:?
AVMutableCaption setText:? setTimeRange:? text? timeRange?
AVMutableCaptionRegion init? initWithIdentifier:? origin? setOrigin:? setSize:? size?
AVPlayer setVideoOutput:? videoOutput?
AVPlayerItemIntegratedTimeline currentTime? seekToTime:toleranceBefore:toleranceAfter:completionHandler:? setCurrentTime:?
AVPlayerItemIntegratedTimelineSnapshot currentTime? duration? setCurrentTime:? setDuration:?
AVPlayerItemRenderedLegibleOutput delegate? delegateQueue? setDelegate:? setDelegate:queue:?
AVPlayerItemSegment setStartDate:? startDate?
AVPlayerVideoOutputConfiguration preferredTransform? setPreferredTransform:?
AVRenderedCaptionImage pixelBuffer? position? setPosition:?
AVSampleBufferDisplayLayer isReadyForDisplay? sampleBufferRenderer
AVSampleBufferVideoRenderer error? flushWithRemovalOfDisplayedImage:completionHandler:? requiresFlushToResumeDecoding? setError:? setStatus:? status?
AXRequest +currentRequest?
CAMetalDisplayLink addToRunLoop:forMode:? delegate? invalidate? isPaused? removeFromRunLoop:forMode:? setDelegate:? setPaused:? setPreferredFrameRateRange:?
CAMetalDisplayLinkUpdate targetTimestamp?
CASpringAnimation initWithPerceptualDuration:bounce: perceptualDuration
CMHeadphoneActivityManager +authorizationStatus?
CMHighFrequencyHeartRateData confidence? date? setDate:?
CMOdometerData setSpeed:? speed? verticalAccuracy?
CPLane init? setStatus:? status?
CPTabBarTemplate selectTemplate: selectTemplateAtIndex:
CSUserQuery +prepare?
EKEventStore requestFullAccessToEventsWithCompletion: requestFullAccessToRemindersWithCompletion: requestWriteOnlyAccessToEventsWithCompletion:
GCController input? setInput:?
GCControllerLiveInput capture?
GCEventInteraction init?
GCVirtualControllerConfiguration hidden? isHidden? setHidden:?
HKActivitySummary isPaused? setPaused:?
HKStateOfMind kind?
HKUnit +appleEffortScoreUnit
HKWorkoutEffortRelationship samples?
HKWorkoutSession activityType? delegate? end? endDate? pause? prepare? resume? setDelegate:? setEndDate:? setStartDate:? setState:? setType:? startDate? state? type? workoutConfiguration?
INEditMessageIntentResponse code? setCode:?
INMessageLinkMetadata setTitle:? title?
INSticker setType:? type?
INUnsendMessagesIntentResponse code? setCode:?
JSValue toInt64
LAContext domainState
LADomainState biometry companion? stateHash
LADomainStateBiometry biometryType? stateHash
LADomainStateCompanion stateHash
LAEnvironment +currentUser? +isCurrentUser? +setCurrentUser:? addObserver:? removeObserver:? setState:? state?
LAEnvironmentMechanism localizedName?
LAEnvironmentMechanismBiometry biometryType? stateHash
LAEnvironmentMechanismCompanion setType:? stateHash type?
LAEnvironmentState biometry
MKMapItem identifier? setIdentifier:?
MKMapItemDetailViewController delegate? setDelegate:?
MKMapSnapshotOptions setPreferredConfiguration:?
MLModelConfiguration functionName? setFunctionName:?
MLStateConstraint dataType?
MTLAccelerationStructureCurveGeometryDescriptor setSegmentCount:?
MTLAccelerationStructureMotionCurveGeometryDescriptor setSegmentCount:?
MTLArchitecture name? setName:?
MTLComputePipelineDescriptor shaderValidation
MTLLogStateDescriptor level? setLevel:?
MTLMeshRenderPipelineDescriptor shaderValidation supportIndirectCommandBuffers?
MTLRenderPipelineDescriptor shaderValidation
MTLResidencySetDescriptor label? setLabel:?
MTLStitchedLibraryDescriptor options? setOptions:?
MTLTileRenderPipelineDescriptor shaderValidation
MXCrashDiagnostic exceptionReason
MXCrashDiagnosticObjectiveCExceptionReason JSONRepresentation? arguments? className? composedMessage? dictionaryRepresentation? exceptionName exceptionType? formatString? setClassName:? setExceptionType:
MXDiagnostic signpostData
MXMetaData isLowPowerModeEnabled? isTestFlightApp lowPowerModeEnabled? pid?
MXSignpostRecord JSONRepresentation? beginTimeStamp category? dictionaryRepresentation? duration? endTimeStamp isInterval name? setCategory:? setDuration:? setName:? subsystem?
NERelayManager +sharedManager? enabled? isEnabled? localizedDescription? setEnabled:? setLocalizedDescription:?
NEVPNIKEv2PPKConfiguration identifier? setIdentifier:?
NLContextualEmbedding revision? setRevision:? unload?
NLContextualEmbeddingResult isString? language? setLanguage:? setString:? string?
NSAdaptiveImageGlyph +contentType? +setContentType:? initWithCoder:?
NSAttributedString +attributedStringWithAttachment:attributes:
NSKeyValueSharedObservers snapshot?
NSLocale regionCode? setRegionCode:?
NSMigrationStage label? setLabel:?
NSObject accessibilityExpandedStatus accessibilityHitTest:withEvent: setAccessibilityCustomActionsBlock: setAccessibilityDirectTouchOptions: setAccessibilityElementsBlock: setAccessibilityFrameBlock: setAccessibilityHeaderElementsBlock: setAccessibilityMagicTapBlock:
NSProcessInfo isDeviceCertifiedFor:
NSStagedMigrationManager container? setContainer:?
NSURLSessionUploadTask cancelByProducingResumeData:?
NSUndoManager redoActionUserInfoValueForKey: redoCount setActionUserInfoValue:forKey: undoActionUserInfoValueForKey: undoCount
PHLivePhotoView contentsRect? setContentsRect:?
PKAddIdentityDocumentConfiguration metadata? setMetadata:?
PKAddPassMetadataPreview localizedDescription? setLocalizedDescription:?
PKDisbursementRequest merchantIdentifier? setMerchantCapabilities:? setMerchantIdentifier:? setSupportedNetworks:? supportedNetworks?
PKPayLaterView action? delegate? setAction:? setDelegate:?
PKToolPicker accessoryItem? delegate? initWithToolItems: setAccessoryItem:? setDelegate:? setSelectedToolItem: toolItems
PKToolPickerCustomItem color? setColor:? setWidth:? width?
PKToolPickerItem identifier? setIdentifier:?
PKToolPickerLassoItem init?
PKToolPickerRulerItem init?
PKToolPickerScribbleItem init?
SCSensitivityAnalyzer init?
UIAccessibilityCustomAction category? setCategory:?
UIActivityCollaborationModeRestriction description?
UICalendarSelectionWeekOfYear delegate? initWithDelegate:? setDelegate:?
UICollectionLayoutSectionOrthogonalScrollingProperties setDecelerationRate:?
UIContentUnavailableView initWithCoder:? isScrollEnabled? setScrollEnabled:?
UIControl performPrimaryAction?
UIDocumentViewController document? setDocument:?
UIDocumentViewControllerLaunchOptions setTitle:? title?
UIFeedbackGenerator +feedbackGeneratorForView:
UIHoverStyle enabled? isEnabled? setEnabled:?
UIImage isHighDynamicRange?
UIImageConfiguration locale? setLocale:?
UIImpactFeedbackGenerator +feedbackGeneratorWithStyle:forView:
UIKeyboardLayoutGuide keyboardDismissPadding setKeyboardDismissPadding: setUsesBottomSafeArea:
UIPageControl progress? setProgress:?
UIPageControlProgress delegate? setDelegate:?
UIPageControlTimerProgress delegate? isRunning? setDelegate:?
UIPencilHoverPose location? setLocation:?
UIPencilInteraction initWithDelegate:?
UIPencilInteractionSqueeze phase? setPhase:? setTimestamp:? timestamp?
UIPencilInteractionTap setTimestamp:? timestamp?
UIScrollView isScrollAnimating isZoomAnimating? setBouncesHorizontally:? setBouncesVertically:? setTransfersHorizontalScrollingToParent: setTransfersVerticalScrollingToParent: stopScrollingAndZooming
UISpringTimingParameters initWithDuration:bounce: initWithDuration:bounce:initialVelocity:
UITab hidden? identifier? image? isHidden? setBadgeValue:? setHidden:? setIdentifier:? setImage:? setParent:? setSubtitle:? setTitle:? setUserInfo:? subtitle? tabBarController? title? userInfo? viewController?
UITabBarController initWithTabs:? isTabBarHidden? mode? setMode:? setTabBarHidden:animated:
UITabBarControllerSidebar delegate? hidden? isHidden? setDelegate:? setHidden:?
UITabGroup children?
UITextCursorDropPositionAnimator cursorView setTextInput:? textInput?
UITextFormattingViewController configuration? init? initWithConfiguration:? setConfiguration:?
UITextFormattingViewControllerComponentGroup components? initWithComponents:? setComponents:?
UITextFormattingViewControllerConfiguration groups? init?
UITextItem range? setRange:?
UITextLoupeSession invalidate?
UITextSelectionDisplayInteraction cursorView delegate? handleViews isActivated? layoutManagedSubviews? setActivated:? setDelegate:? setNeedsSelectionUpdate setTextInput:? textInput?
UITextSelectionRect setTransform:? transform?
UITextView allowedWritingToolsResultOptions borderStyle? isWritingToolsActive setAllowedWritingToolsResultOptions: setBorderStyle:? setWritingToolsBehavior: writingToolsBehavior
UITraitCollection imageDynamicRange listEnvironment sceneCaptureState setImageDynamicRange: setListEnvironment: setSceneCaptureState:
UIUpdateActionPhase +afterCATransactionCommit +afterUpdateComplete +beforeCATransactionCommit
UIUpdateInfo completionDeadlineTime modelTime
UIUpdateLink +updateLinkForView: +updateLinkForWindowScene: addActionToPhase:handler: enabled? isEnabled? setEnabled:? setPreferredFrameRateRange:? setRequiresContinuousUpdates:
UIView updateTraitsIfNeeded
UIViewController setPreferredTransition: updateTraitsIfNeeded
UIZoomTransitionAlignmentRectContext setSourceView:? sourceView? zoomedViewController
UIZoomTransitionInteractionContext location? setLocation:? setVelocity:? velocity? willBegin
UIZoomTransitionOptions setInteractiveDismissShouldBegin:
UIZoomTransitionSourceViewProviderContext zoomedViewController
VNCalculateImageAestheticsScoresRequest results?
VNDetectAnimalBodyPoseRequest results?
VNDetectHumanBodyPose3DRequest init? initWithCompletionHandler:? results?
VNGenerateForegroundInstanceMaskRequest results?
VNGeneratePersonInstanceMaskRequest results?
VNPoint3D position? setPosition:?
VNRecognizedPoint3D identifier? setIdentifier:?
VNTrackHomographicImageRegistrationRequest init? initWithCompletionHandler:? results?
VNTrackOpticalFlowRequest init? initWithCompletionHandler:? results?
VNTrackTranslationalImageRegistrationRequest init? initWithCompletionHandler:? results?
WKWebView isWritingToolsActive
WKWebViewConfiguration setSupportsAdaptiveImageGlyph: setWritingToolsBehavior: supportsAdaptiveImageGlyph writingToolsBehavior
WKWebsiteDataStore +dataStoreForIdentifier: +fetchAllDataStoreIdentifiers: +removeDataStoreForIdentifier:completionHandler: identifier? setIdentifier:?
"""
